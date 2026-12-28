// 来自「书斋」，合并进「阅」（2026-12-13）
import Foundation

/// Wi-Fi 传书网页（GET / 返回）
enum YUEUploadPage {
    /// 937 带访问令牌的上传页：上传/书单请求都带 ?t=
    static func html(token937: String) -> String {
        html.replacingOccurrences(of: "__YUE_TOKEN937__", with: token937)
    }
    static let html = #"""
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>阅 · Wi-Fi 传书</title>
<style>
  * { box-sizing: border-box; }
  body { margin: 0; font-family: -apple-system, "PingFang SC", "Microsoft YaHei", sans-serif;
         background: #f5f1e8; color: #3b3326; }
  .wrap { max-width: 720px; margin: 0 auto; padding: 32px 20px; }
  h1 { font-size: 26px; margin: 0 0 6px; letter-spacing: 2px; }
  .sub { color: #8a7d66; margin-bottom: 24px; font-size: 14px; }
  #drop { border: 2px dashed #b9a681; border-radius: 16px; padding: 48px 20px; text-align: center;
          background: #fffdf8; cursor: pointer; transition: all .2s; }
  #drop.over { background: #f3ead6; border-color: #8c6d3f; }
  #drop p { margin: 8px 0; }
  .btn { display: inline-block; margin-top: 12px; padding: 10px 24px; border-radius: 999px;
         background: #8c6d3f; color: #fff; font-size: 15px; border: none; cursor: pointer; }
  .hint { font-size: 13px; color: #9b8f78; }
  ul { list-style: none; padding: 0; margin: 24px 0 0; }
  li { background: #fffdf8; border-radius: 12px; padding: 12px 14px; margin-bottom: 10px;
       box-shadow: 0 1px 2px rgba(0,0,0,.05); }
  .row { display: flex; justify-content: space-between; gap: 12px; font-size: 14px; }
  .name { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .state { flex-shrink: 0; color: #8a7d66; }
  .bar { height: 6px; background: #eee4d0; border-radius: 3px; margin-top: 8px; overflow: hidden; }
  .bar i { display: block; height: 100%; width: 0; background: #8c6d3f; transition: width .15s; }
  li.ok .bar i { background: #4f8a4b; } li.err .bar i { background: #c0392b; }
  li.err .state { color: #c0392b; } li.ok .state { color: #4f8a4b; }
  #books { margin-top: 32px; font-size: 13px; color: #8a7d66; }
</style>
</head>
<body>
<div class="wrap">
  <h1>阅 · Wi-Fi 传书</h1>
  <div class="sub">请保持手机上「传书」页面打开，传输期间不要锁屏。</div>
  <div id="drop">
    <p style="font-size:18px">把书拖到这里</p>
    <p class="hint">支持 .txt / .epub / .pdf，可一次选择多个文件</p>
    <button class="btn" type="button" id="pick">选择文件</button>
    <input type="file" id="file" multiple accept=".txt,.epub,.pdf" style="display:none">
  </div>
  <ul id="list"></ul>
  <div id="books"></div>
</div>
<script>
const drop = document.getElementById('drop');
const input = document.getElementById('file');
const list = document.getElementById('list');
const allowed = ['txt', 'epub', 'pdf'];
const queue = [];
const TOKEN937 = '__YUE_TOKEN937__';
let busy = false;

document.getElementById('pick').onclick = e => { e.stopPropagation(); input.click(); };
drop.onclick = () => input.click();
input.onchange = () => { addFiles(input.files); input.value = ''; };
['dragenter', 'dragover'].forEach(t => drop.addEventListener(t, e => {
  e.preventDefault(); drop.classList.add('over'); }));
['dragleave', 'drop'].forEach(t => drop.addEventListener(t, e => {
  e.preventDefault(); drop.classList.remove('over'); }));
drop.addEventListener('drop', e => addFiles(e.dataTransfer.files));

function fmt(n) {
  if (n < 1024) return n + ' B';
  if (n < 1048576) return (n / 1024).toFixed(1) + ' KB';
  return (n / 1048576).toFixed(1) + ' MB';
}

function addFiles(files) {
  for (const f of files) {
    const li = document.createElement('li');
    li.innerHTML = '<div class="row"><span class="name"></span><span class="state"></span></div><div class="bar"><i></i></div>';
    li.querySelector('.name').textContent = f.name + '（' + fmt(f.size) + '）';
    list.prepend(li);
    const ext = f.name.split('.').pop().toLowerCase();
    if (!allowed.includes(ext)) { setState(li, 'err', '格式不支持', 100); continue; }
    setState(li, '', '等待中', 0);
    queue.push({ file: f, li: li });
  }
  next();
}

function setState(li, cls, text, pct) {
  li.className = cls;
  li.querySelector('.state').textContent = text;
  li.querySelector('.bar i').style.width = pct + '%';
}

function next() {
  if (busy || queue.length === 0) return;
  busy = true;
  const { file, li } = queue.shift();
  const form = new FormData();
  form.append('file', file, file.name);
  const xhr = new XMLHttpRequest();
  xhr.open('POST', '/upload?t=' + encodeURIComponent(TOKEN937));
  xhr.upload.onprogress = e => {
    if (e.lengthComputable) {
      const p = Math.round(e.loaded / e.total * 100);
      setState(li, '', p < 100 ? '上传中 ' + p + '%' : '处理中…', p);
    }
  };
  xhr.onload = () => {
    let msg = '';
    try { msg = JSON.parse(xhr.responseText).message || ''; } catch (_) {}
    if (xhr.status === 200) setState(li, 'ok', '✓ ' + (msg || '已上传'), 100);
    else setState(li, 'err', '失败：' + (msg || xhr.status), 100);
    done();
  };
  xhr.onerror = () => { setState(li, 'err', '网络错误，请确认手机在同一 Wi-Fi', 100); done(); };
  xhr.send(form);
}

function done() { busy = false; next(); if (queue.length === 0) setTimeout(loadBooks, 1500); }

function loadBooks() {
  fetch('/list?t=' + encodeURIComponent(TOKEN937)).then(r => r.json()).then(d => {
    if (d.books && d.books.length)
      document.getElementById('books').textContent = '书架上共 ' + d.books.length + ' 本：' + d.books.slice(0, 30).join('、');
  }).catch(() => {});
}
loadBooks();
</script>
</body>
</html>
"""#
}
