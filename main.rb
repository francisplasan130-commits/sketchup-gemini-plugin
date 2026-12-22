# encoding: UTF-8
require 'sketchup.rb'
require 'json'
require 'base64'
require 'tmpdir'
require 'fileutils'

module GeminiLiveEditor
  def self.version
    '2.2.0'
  end

  unless file_loaded?(__FILE__)
    UI.menu('Extensions').add_item('Gemini Live Editor') { show_dialog }
    file_loaded(__FILE__)
  end

  def self.get_selection_context
    model = Sketchup.active_model
    sel = model.selection
    return "ไม่มีวัตถุที่ถูกเลือกอยู่ (Active Entities: #{model.active_entities.length} ชิ้น)" if sel.empty?

    info = sel.first(10).map.with_index(1) do |ent, i|
      bb = ent.bounds
      w = bb.width.to_m.round(3)
      d = bb.depth.to_m.round(3)
      h = bb.height.to_m.round(3)
      "#{i}. #{ent.typename} (ขนาดประมาณ #{w}m x #{d}m x #{h}m)"
    end
    "เลือกอยู่ทั้งหมด #{sel.length} ชิ้น:\n" + info.join("\n")
  end

  def self.capture_viewport_base64
    view = Sketchup.active_model.active_view
    img_path = File.join(Dir.tmpdir, "gemini_skp_view_#{Process.pid}.jpg")
    opts = {
      filename: img_path,
      width: 800,
      height: 600,
      antialias: true,
      compression: 0.75
    }
    ok = view.write_image(opts)
    return nil unless ok && File.exist?(img_path)
    data = Base64.strict_encode64(File.binread(img_path))
    File.delete(img_path) rescue nil
    data
  rescue => _e
    nil
  end

  def self.show_dialog
    dialog = UI::HtmlDialog.new(
      dialog_title: "Gemini Live Editor v#{version}",
      preferences_key: 'com.gemini.live_editor_v22',
      width: 450,
      height: 680,
      resizable: true
    )

    dialog.set_html(build_html)

    dialog.add_action_callback('request_context') do |_ctx, include_image|
      payload = {
        context: get_selection_context,
        image: include_image ? capture_viewport_base64 : nil
      }
      dialog.execute_script("receiveContext(#{payload.to_json});")
    end

    dialog.add_action_callback('apply_ruby') do |_ctx, code, reply_text|
      model = Sketchup.active_model
      model.start_operation('Gemini Live Edit', true)
      begin
        eval(code, TOPLEVEL_BINDING)
        model.commit_operation
        model.active_view.invalidate
        res = { ok: true, message: "#{reply_text} (กด Ctrl+Z ย้อนกลับได้)" }
        dialog.execute_script("onApplyResult(#{res.to_json});")
      rescue => e
        model.abort_operation
        res = { ok: false, message: "รันคำสั่งไม่สำเร็จ: #{e.message}" }
        dialog.execute_script("onApplyResult(#{res.to_json});")
      end
    end

    dialog.add_action_callback('save_and_reload') do |_ctx, new_code|
      target = __FILE__
      backup = "#{target}.bak"
      begin
        FileUtils.cp(target, backup) if File.exist?(target)
        File.write(target, new_code, encoding: 'UTF-8')
        load target
        UI.start_timer(0.2, false) do
          dialog.close
          GeminiLiveEditor.show_dialog
        end
      rescue Exception => e
        FileUtils.cp(backup, target) if File.exist?(backup)
        load target rescue nil
        err = { ok: false, message: "อัปเดตไม่สำเร็จ (กู้คืนเวอร์ชันเดิมแล้ว): #{e.message}" }
        dialog.execute_script("onUpdateResult(#{err.to_json});")
      end
    end

    dialog.show
  end

  def self.build_html
    <<-'HTML'
      <!DOCTYPE html>
      <html lang="th">
      <head>
        <meta charset="UTF-8">
        <style>
          * { box-sizing: border-box; }
          body { font-family: sans-serif; margin: 0; padding: 12px; background: #f4f6f8; color: #222; display: flex; flex-direction: column; height: 100vh; }
          .header { display: flex; justify-content: space-between; align-items: center; margin-bottom: 8px; gap: 6px; }
          .header h3 { margin: 0; font-size: 15px; color: #1a73e8; }
          .header-btns { display: flex; gap: 6px; }
          .btn-sm { background: #fff; border: 1px solid #ccc; color: #444; padding: 4px 9px; border-radius: 6px; font-size: 12px; cursor: pointer; }
          .btn-sm:hover { background: #eee; }
          .btn-update { border-color: #1a73e8; color: #1a73e8; font-weight: bold; }
          .btn-update:disabled { opacity: 0.5; cursor: not-allowed; }
          details.settings { background: #fff; border: 1px solid #ddd; border-radius: 8px; padding: 8px 10px; margin-bottom: 10px; font-size: 12px; }
          details.settings summary { cursor: pointer; font-weight: bold; color: #444; }
          .settings label { display: block; margin-top: 8px; font-weight: bold; }
          .settings input { width: 100%; padding: 6px 8px; margin-top: 3px; border: 1px solid #ccc; border-radius: 5px; }
          #chatLog { flex: 1; overflow-y: auto; background: #fff; border: 1px solid #ddd; border-radius: 8px; padding: 10px; margin-bottom: 10px; display: flex; flex-direction: column; gap: 10px; }
          .msg { padding: 8px 10px; border-radius: 8px; font-size: 13px; max-width: 92%; line-height: 1.45; word-wrap: break-word; }
          .msg.user { align-self: flex-end; background: #e8f0fe; color: #174ea6; }
          .msg.ai { align-self: flex-start; background: #f1f3f4; color: #202124; }
          .msg.ok { align-self: flex-start; background: #e6f4ea; color: #137333; }
          .msg.err { align-self: flex-start; background: #fce8e6; color: #c5221f; }
          .thumb { max-width: 150px; border-radius: 6px; margin-top: 6px; border: 1px solid #ccc; display: block; }
          .controls { display: flex; flex-direction: column; gap: 6px; }
          .opt-row { display: flex; align-items: center; justify-content: space-between; font-size: 12px; color: #444; }
          .opt-row label { display: flex; align-items: center; gap: 6px; cursor: pointer; }
          textarea { width: 100%; padding: 8px; border: 1px solid #ccc; border-radius: 8px; resize: none; font-family: inherit; font-size: 13px; }
          #runBtn { width: 100%; padding: 10px; background: #1a73e8; color: #fff; border: none; border-radius: 8px; font-weight: bold; font-size: 13px; cursor: pointer; }
          #runBtn:disabled { background: #9aa0a6; cursor: not-allowed; }
        </style>
      </head>
      <body>
        <div class="header">
          <h3>Gemini Live Editor v2.2</h3>
          <div class="header-btns">
            <button class="btn-sm btn-update" id="updateBtn" onclick="updateFromGitHub()">🔄 อัปเดต</button>
            <button class="btn-sm" onclick="clearChat()">ล้างแชต</button>
          </div>
        </div>

        <details class="settings" id="settingsBox" open>
          <summary>ตั้งค่า API Key, โมเดล และลิงก์อัปเดต GitHub</summary>
          <label>Gemini API Key</label>
          <input type="password" id="apiKey" placeholder="วาง API Key จาก Google AI Studio" />
          <label>ชื่อโมเดล (Model ID)</label>
          <input type="text" id="modelName" list="modelList" value="gemini-3.5-flash-lite" />
          <datalist id="modelList">
            <option value="gemini-3.5-flash-lite">gemini-3.5-flash-lite (ฟรี เร็ว)</option>
            <option value="gemini-helium">gemini-helium (ฟรี ฉลาดขึ้น)</option>
            <option value="gemini-4-neon">gemini-4-neon (ต้องผูก Billing)</option>
          </datalist>
          <label>ลิงก์ GitHub Raw (ไฟล์ main.rb สำหรับกดอัปเดต)</label>
          <input type="text" id="githubUrl" placeholder="https://raw.githubusercontent.com/user/repo/main/main.rb" />
        </details>

        <div id="chatLog">
          <div class="msg ai">พร้อมใช้งานครับ! พิมพ์สั่งสร้างหรือแก้ไขโมเดลได้เลย ระบบจะทำให้ใน SketchUp ทันทีครับ</div>
        </div>

        <div class="controls">
          <div class="opt-row">
            <label><input type="checkbox" id="useVision" checked /> ส่งภาพหน้าจอ 3 มิติให้ AI ดู</label>
            <span id="turnCount">ประวัติ: 0 รอบ</span>
          </div>
          <textarea id="prompt" rows="3" placeholder="พิมพ์คำสั่ง เช่น: สร้างกล่อง 3x4 เมตร สูง 3 เมตร (กด Ctrl+Enter เพื่อส่ง)"></textarea>
          <button id="runBtn" onclick="startEdit()">สั่งแก้ไขโมเดลทันที</button>
        </div>

        <script>
          let chatHistory = [];
          let pendingPrompt = "";
          let lastRubyError = "";

          window.addEventListener('DOMContentLoaded', () => {
            const savedKey = localStorage.getItem('gemini_skp_api_key');
            const savedModel = localStorage.getItem('gemini_skp_model');
            const savedGh = localStorage.getItem('gemini_skp_github_url');
            if (savedKey) {
              document.getElementById('apiKey').value = savedKey;
              document.getElementById('settingsBox').open = false;
            }
            if (savedModel && savedModel !== 'gemini-2.5-flash') {
              document.getElementById('modelName').value = savedModel;
            }
            if (savedGh) {
              document.getElementById('githubUrl').value = savedGh;
            }
            document.getElementById('prompt').addEventListener('keydown', (e) => {
              if (e.ctrlKey && e.key === 'Enter') startEdit();
            });
          });

          function appendMsg(html, cls) {
            const log = document.getElementById('chatLog');
            const div = document.createElement('div');
            div.className = 'msg ' + cls;
            div.innerHTML = html;
            log.appendChild(div);
            log.scrollTop = log.scrollHeight;
            return div;
          }

          function escapeHtml(str) {
            return String(str).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
          }

          function updateTurnCount() {
            document.getElementById('turnCount').textContent = 'ประวัติ: ' + (chatHistory.length / 2) + ' รอบ';
          }

          function clearChat() {
            chatHistory = [];
            lastRubyError = "";
            updateTurnCount();
            document.getElementById('chatLog').innerHTML =
              '<div class="msg ai">ล้างประวัติการคุยแล้วครับ สั่งงานใหม่ได้เลย</div>';
          }

          async function updateFromGitHub() {
            let url = document.getElementById('githubUrl').value.trim();
            if (!url) {
              document.getElementById('settingsBox').open = true;
              appendMsg('กรุณาวางลิงก์ GitHub Raw ของไฟล์ main.rb ในช่องตั้งค่าก่อนครับ', 'err');
              return;
            }
            if (url.includes('github.com') && url.includes('/blob/')) {
              url = url.replace('https://github.com/', 'https://raw.githubusercontent.com/').replace('/blob/', '/');
              document.getElementById('githubUrl').value = url;
            }
            localStorage.setItem('gemini_skp_github_url', url);

            const btn = document.getElementById('updateBtn');
            btn.disabled = true;
            btn.textContent = 'กำลังโหลด...';
            appendMsg('กำลังดาวน์โหลดเวอร์ชันล่าสุดจาก GitHub...', 'ai');

            try {
              const sep = url.includes('?') ? '&' : '?';
              const res = await fetch(url + sep + 't=' + Date.now());
              if (!res.ok) throw new Error('ดาวน์โหลดไม่สำเร็จ (HTTP ' + res.status + ')');
              const newCode = await res.text();
              if (!newCode.includes('module GeminiLiveEditor')) {
                throw new Error('ไฟล์ที่โหลดมาไม่ใช่โค้ดของ Gemini Live Editor');
              }
              sketchup.save_and_reload(newCode);
            } catch (err) {
              appendMsg('❌ ' + escapeHtml(err.message), 'err');
              btn.disabled = false;
              btn.textContent = '🔄 อัปเดต';
            }
          }

          function onUpdateResult(res) {
            const btn = document.getElementById('updateBtn');
            btn.disabled = false;
            btn.textContent = '🔄 อัปเดต';
            appendMsg((res.ok ? '✅ ' : '❌ ') + escapeHtml(res.message), res.ok ? 'ok' : 'err');
          }

          function startEdit() {
            const key = document.getElementById('apiKey').value.trim();
            const modelName = document.getElementById('modelName').value.trim();
            const ghUrl = document.getElementById('githubUrl').value.trim();
            pendingPrompt = document.getElementById('prompt').value.trim();
            if (!key) {
              document.getElementById('settingsBox').open = true;
              appendMsg('กรุณากรอก Gemini API Key ก่อนครับ', 'err');
              return;
            }
            if (!pendingPrompt) return;

            localStorage.setItem('gemini_skp_api_key', key);
            if (modelName) localStorage.setItem('gemini_skp_model', modelName);
            if (ghUrl) localStorage.setItem('gemini_skp_github_url', ghUrl);

            document.getElementById('prompt').value = '';
            document.getElementById('runBtn').disabled = true;
            document.getElementById('runBtn').textContent = 'กำลังสร้างและแก้ไขโมเดล...';
            sketchup.request_context(document.getElementById('useVision').checked);
          }

          async function receiveContext(payload) {
            const key = document.getElementById('apiKey').value.trim();
            const modelName = document.getElementById('modelName').value.trim() || 'gemini-3.5-flash-lite';

            let userBubble = escapeHtml(pendingPrompt);
            if (payload.image) {
              userBubble += `<img class="thumb" src="data:image/jpeg;base64,${payload.image}" />`;
            }
            appendMsg(userBubble, 'user');

            const systemInstruction =
              "You are a SketchUp Ruby API automation engine. You MUST respond ONLY with a valid JSON object containing two keys: " +
              "\"reply\" (a short, friendly Thai summary of what you just created or modified) and " +
              "\"ruby_code\" (executable SketchUp Ruby API code with NO markdown fences). " +
              "Rules for ruby_code: Use `model = Sketchup.active_model`, `entities = model.active_entities`, `sel = model.selection`. " +
              "Always use SketchUp metric unit methods like `.m`, `.cm`, `.mm`. " +
              "Do NOT call start_operation or commit_operation (handled by host). " +
              "Use the attached 3D viewport screenshot and conversation history to modify existing geometry accurately.";

            let errorHint = lastRubyError ? `\n[หมายเหตุ: รอบก่อนหน้าเกิดข้อผิดพลาด: ${lastRubyError}]` : "";
            const userText = `สถานะโมเดลปัจจุบัน:\n${payload.context}${errorHint}\n\nคำสั่งผู้ใช้: ${pendingPrompt}`;

            const currentParts = [];
            if (payload.image) {
              currentParts.push({ inline_data: { mime_type: "image/jpeg", data: payload.image } });
            }
            currentParts.push({ text: userText });

            const requestContents = [
              ...chatHistory,
              { role: "user", parts: currentParts }
            ];

            try {
              const res = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${modelName}:generateContent?key=${key}`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({
                  system_instruction: { parts: [{ text: systemInstruction }] },
                  contents: requestContents,
                  generationConfig: { responseMimeType: "application/json" }
                })
              });

              const data = await res.json();
              if (!res.ok) throw new Error(data.error?.message || 'เรียก API ไม่สำเร็จ');

              const rawText = data.candidates[0].content.parts[0].text || "";
              let replyText = "ดำเนินการเรียบร้อยครับ";
              let code = "";

              try {
                const cleaned = rawText.replace(/^```json\s*/i, '').replace(/```$/i, '').trim();
                const parsed = JSON.parse(cleaned);
                replyText = parsed.reply || replyText;
                code = (parsed.ruby_code || "").replace(/```ruby/gi, '').replace(/```/g, '').trim();
              } catch (_parseErr) {
                const match = rawText.match(/```(?:ruby)?\s*([\s\S]*?)```/i);
                code = match ? match[1].trim() : rawText.trim();
              }

              if (!code) throw new Error("AI ไม่ได้สร้างคำสั่งแก้ไขโมเดล ลองสั่งใหม่อีกครั้งครับ");

              chatHistory.push({ role: "user", parts: [{ text: userText }] });
              chatHistory.push({ role: "model", parts: [{ text: JSON.stringify({ reply: replyText, ruby_code: code }) }] });
              if (chatHistory.length > 20) chatHistory = chatHistory.slice(-20);
              lastRubyError = "";
              updateTurnCount();

              sketchup.apply_ruby(code, replyText);
            } catch (err) {
              appendMsg('API Error: ' + escapeHtml(err.message), 'err');
            } finally {
              document.getElementById('runBtn').disabled = false;
              document.getElementById('runBtn').textContent = 'สั่งแก้ไขโมเดลทันที';
            }
          }

          function onApplyResult(res) {
            if (res.ok) {
              appendMsg('✅ ' + escapeHtml(res.message), 'ok');
            } else {
              lastRubyError = res.message;
              appendMsg('❌ ' + escapeHtml(res.message) + '<br><small>(พิมพ์ว่า "แก้ให้หน่อย" เพื่อให้ AI ลองใหม่ได้ครับ)</small>', 'err');
            }
          }
        </script>
      </body>
      </html>
    HTML
  end
end
