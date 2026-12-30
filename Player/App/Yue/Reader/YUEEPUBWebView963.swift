// 963 从 YUEEPUBReaderView 拆出 WKWebView 封装（避 swift-frontend 崩，逻辑不变）
import SwiftUI
import UIKit
import WebKit

// MARK: - WKWebView 封装

/// 带「高亮」菜单的 WKWebView
final class YUEYueEPUBWebView: WKWebView {
    var onHighlight: (() -> Void)?
    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        let item = UIAction(title: "高亮", image: UIImage(systemName: "highlighter")) { [weak self] _ in self?.onHighlight?() }
        builder.insertChild(UIMenu(title: "", options: .displayInline, children: [item]), atStartOfMenu: .standardEdit)
    }
}

struct YUEEPUBWebView: UIViewRepresentable {
    let book: YUEBook
    let chapter: Int
    let startRatio: Double
    let findText: String?
    let jumpToken: Int
    let style: YUEEPUBStyle
    let conversion: YUEConversionMode
    var anchor937: String? = nil   // 937 章内锚点（同章/跨章链接 #fragment）
    var highlights851: [YUEHighlight] = []      // 851 本章高亮（渲染+改色生效）
    var followText851: String = ""              // 851 听书当前句（跟读高亮滚动）
    var followStyle851: YUEFollowStyle = .background
    var onTapCenter: () -> Void
    var onScroll: (Int, Double) -> Void
    var onReachEnd: (Int) -> Void
    var onPrevChapter: () -> Void
    var onNextChapter: () -> Void
    var onOpenChapter: (Int, String?) -> Void
    var onExternalLink937: (URL) -> Void = { _ in }
    var onNotice937: (String) -> Void = { _ in }
    var onNonSpine937: (Bool) -> Void = { _ in }
    var onPageInfo937: (Int, Int) -> Void = { _, _ in }
    var onLoadError: (String) -> Void = { _ in }   // 936
    var onLoadSuccess941: (Int) -> Void = { _ in }   // 941 spine 章加载成功回报（go 落进度用）
    var onHighlight: (Int, String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> YUEYueEPUBWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(YUEYueWeakScriptHandler(context.coordinator), name: "yue")
        config.userContentController.addUserScript(
            WKUserScript(source: Self.bridgeJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let wv = YUEYueEPUBWebView(frame: .zero, configuration: config)
        wv.isOpaque = false
        wv.navigationDelegate = context.coordinator
        wv.scrollView.contentInsetAdjustmentBehavior = .always
        wv.onHighlight = { [weak coord = context.coordinator] in coord?.highlightSelection() }
        context.coordinator.webView = wv
        // 936 点按/滑动改原生手势接管：原靠页面内 JS click/touchend，封面章（图片/SVG/链接包裹）
        // 与分页滚动手势下 click/touchend 会被吞，翻不了页、工具栏也唤不出，整页卡死。
        // 原生手势与 WebView 内部手势同时识别、不取消触摸，链接与选字照常（点前查 JS 状态避让）。
        let tap936 = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap936(_:)))
        tap936.delegate = context.coordinator
        tap936.cancelsTouchesInView = false
        wv.addGestureRecognizer(tap936)
        for dir in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe936 = UISwipeGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSwipe936(_:)))
            swipe936.direction = dir
            swipe936.delegate = context.coordinator
            swipe936.cancelsTouchesInView = false
            wv.addGestureRecognizer(swipe936)
        }
        // 968 章界滑动兜底：pan 在 began 同步记原生 offset，ended 按位移判定，
        // 不走异步 JS（回弹后 scrollX 已变，atStart 判定失效是滑不回上一章根因）
        let pan968 = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan968(_:)))
        pan968.delegate = context.coordinator
        pan968.cancelsTouchesInView = false
        wv.addGestureRecognizer(pan968)
        return wv
    }

    func updateUIView(_ wv: YUEYueEPUBWebView, context: Context) {
        let c = context.coordinator
        c.parent = self
        let bg = UIColor(style.theme.bg)
        wv.backgroundColor = bg
        wv.scrollView.backgroundColor = bg
        c.setPaged(style.paged)
        if chapter != c.loadedChapter || conversion != c.loadedConversion || jumpToken != c.lastJump {
            let jumped851 = jumpToken != c.lastJump
            c.lastJump = jumpToken
            c.load(chapter: chapter, forceRatio851: jumped851 ? startRatio : nil)
        } else if style != c.appliedStyle {
            c.applyStyle()
            c.applyHighlights851()   // 851 样式重注入后高亮/跟读别丢
            c.applyFollow851()
        } else {
            c.applyHighlights851()   // 851 内部按签名判变，改色/新增立即生效
            c.applyFollow851()
        }
    }

    static func dismantleUIView(_ wv: YUEYueEPUBWebView, coordinator: Coordinator) {
        wv.configuration.userContentController.removeScriptMessageHandler(forName: "yue")
    }

    /// 滚动上报进度；点左右 30% 翻一屏，到顶/底再点换章；点中间呼出工具栏
    /// 1.23.271：分页时（window.__yuePaged）横向一屏一页，左右滑 / 点左右翻页，首页右滑、末页左滑换章
    static let bridgeJS = """
    (function(){
      var post=function(m){ window.webkit.messageHandlers.yue.postMessage(m); };
      window.__yuePost937=post;   // 937 原生侧 JS 回报（定位失败等）
      var paged=function(){ return window.__yuePaged===true; };
      var W=function(){ return window.innerWidth; };
      var maxY=function(){ return document.documentElement.scrollHeight-window.innerHeight; };
      var maxX=function(){ return Math.max(0, document.documentElement.scrollWidth-W()); };
      var ratio=function(){ if(paged()){ var m=maxX(); return m>0?window.scrollX/m:1; } var h=maxY(); return h>0?window.scrollY/h:1; };
      window.__yueGo=function(r){
        if(paged()){ var w=W(), m=maxX(); var x=Math.min(Math.round(r*m/w)*w, Math.ceil(m/w)*w); window.scrollTo(Math.max(0,x),0); }
        else { window.scrollTo(0,maxY()*r); }
      };
      window.__yueSnap=function(){ if(paged()){ var w=W(); window.scrollTo(Math.round(window.scrollX/w)*w,0); } };
      // 937 章内页码（分页模式）：当前页/总页数随滚动上报给页脚
      window.__yuePageInfo937=function(){
        if(paged()){ var w=W(); return {page:Math.round(window.scrollX/w)+1,
          pages:Math.max(1,Math.ceil(document.documentElement.scrollWidth/w))}; }
        return {page:1,pages:1};
      };
      window.__yuePostPage937=function(){ var i=window.__yuePageInfo937();
        post({type:'scroll',ratio:ratio(),page:i.page,pages:i.pages}); };
      var t=null;
      window.addEventListener('scroll',function(){ clearTimeout(t); t=setTimeout(function(){
        window.__yuePostPage937();
      },250);});
      window.addEventListener('resize',function(){ setTimeout(window.__yueSnap,60); });
      // 851 高亮/跟读：把文本节点里的目标句包进 <mark>（原 EPUB 高亮只存不显、跟读无渲染）
      window.__yueUnwrap851=function(cls){
        document.querySelectorAll('mark.'+cls).forEach(function(m){
          var p=m.parentNode; if(!p) return;
          while(m.firstChild) p.insertBefore(m.firstChild,m);
          p.removeChild(m); p.normalize();
        });
      };
      window.__yueWrap851=function(needle,cls,css){
        if(!needle || !document.body) return null;
        var walker=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT);
        var node;
        while(node=walker.nextNode()){
          if(node.parentElement && node.parentElement.closest('mark.'+cls)) continue;
          var idx=node.nodeValue.indexOf(needle);
          if(idx>=0){
            var r=document.createRange();
            r.setStart(node,idx); r.setEnd(node,idx+needle.length);
            var m=document.createElement('mark'); m.className=cls; m.style.cssText=css;
            try{ r.surroundContents(m); }catch(e){ return null; }
            return m;
          }
        }
        return null;
      };
      window.__yueHL851=function(list){
        window.__yueUnwrap851('yue-hl851');
        (list||[]).forEach(function(it){
          var css='background:'+it.c+';color:inherit;border-radius:2px;padding:0 1px;';
          var parts=String(it.t||'').split('\n');
          for(var i=0;i<parts.length;i++){
            var t=parts[i].trim();
            if(t.length>=2 && window.__yueWrap851(t,'yue-hl851',css)) break;
            if(t.length>24 && window.__yueWrap851(t.slice(0,24),'yue-hl851',css)) break;
          }
        });
      };
      window.__yueFollow851=function(text,style){
        window.__yueUnwrap851('yue-follow851');
        if(!text) return;
        var css = style==='underline'
          ? 'background:transparent;color:inherit;text-decoration:underline;text-decoration-thickness:2px;text-underline-offset:3px;'
          : 'background:rgba(230,150,80,0.38);color:inherit;border-radius:2px;padding:0 1px;';
        var m=window.__yueWrap851(text,'yue-follow851',css) || window.__yueWrap851(text.slice(0,18),'yue-follow851',css);
        if(m){ m.scrollIntoView({block:'center',behavior:'smooth'});
               if(window.__yueSnap) setTimeout(window.__yueSnap,380); }
      };
      // 936 原生手势查状态/翻页：链接与选字避让，封面图片/SVG 不再吞点按
      window.__yueState936=function(x,y){
        var el=document.elementFromPoint(x,y);
        var a=el&&el.closest?el.closest('a'):null;
        var sel=window.getSelection();
        return JSON.stringify({link:!!(a&&a.getAttribute('href')),
          sel:!!(sel&&sel.toString().length>0), paged:paged(),
          atStart:paged()?window.scrollX<=2:window.scrollY<=2,
          atEnd:paged()?window.scrollX>=maxX()-2:window.scrollY>=maxY()-2});
      };
      // 937 同章/跨章锚点定位（脚注回跳、目录锚点）
      window.__yueAnchor937=function(id){
        var el=document.getElementById(id);
        if(!el){ var list=document.getElementsByName(id); if(list.length) el=list[0]; }
        if(!el) return false;
        el.scrollIntoView({block:'start'});
        if(window.__yueSnap) setTimeout(window.__yueSnap,60);
        setTimeout(function(){ if(window.__yuePostPage937) window.__yuePostPage937(); },320);
        return true;
      };
      window.__yueTurn936=function(dir){
        if(paged()){
          var w=W();
          if(dir<0){ if(window.scrollX<=2) return 'prev';
            window.scrollTo({left:Math.max(0,Math.round(window.scrollX/w)*w-w),top:0,behavior:'smooth'}); return 'turned'; }
          if(window.scrollX>=maxX()-2) return 'next';
          window.scrollTo({left:Math.round(window.scrollX/w)*w+w,top:0,behavior:'smooth'}); return 'turned';
        }
        if(dir<0){ if(window.scrollY<=2) return 'prev';
          window.scrollBy({top:-window.innerHeight*0.88,behavior:'smooth'}); return 'turned'; }
        if(window.scrollY>=maxY()-2) return 'next';
        window.scrollBy({top:window.innerHeight*0.88,behavior:'smooth'}); return 'turned';
      };
    })();
    """

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler, UIGestureRecognizerDelegate {
        var parent: YUEEPUBWebView
        weak var webView: YUEYueEPUBWebView?
        var loadedChapter = -1
        var loadedConversion: YUEConversionMode = .none
        var lastJump = -1
        var appliedStyle: YUEEPUBStyle?
        private var lastRatio: Double = 0
        private var lastHLSig851 = "\u{1}"        // 851 已渲染高亮签名
        private var lastFollowSig851 = "\u{1}"    // 851 已渲染跟读句签名
        private var pendingRatio: Double = 0
        private var pendingFind: String?
        private var pendingAnchor937: String?
        private var nonSpine937 = false       // 937 当前是非 spine 页（脚注等），不写进度/不换章
        private var loadSeq937 = 0            // 937 后台繁简副本生成序号，过期结果不加载
        private var loading968 = false        // 968 换章加载中（旧页还在屏上）不响应章界滑动，防连跳

        init(_ p: YUEEPUBWebView) { parent = p }

        private var paged: Bool?
        /// 分页：横向整屏分页滚动，不留安全区内边距（边距由 CSS 给）；滚动：原设置
        func setPaged(_ on: Bool) {
            guard paged != on, let sv = webView?.scrollView else { return }
            paged = on
            sv.isPagingEnabled = on
            sv.contentInsetAdjustmentBehavior = on ? .never : .always
            sv.showsHorizontalScrollIndicator = !on
            sv.alwaysBounceVertical = !on
            sv.alwaysBounceHorizontal = on
            sv.isDirectionalLockEnabled = true
        }

        func load(chapter: Int, forceRatio851: Double? = nil) {
            let book = parent.book
            guard let wv = webView, book.chapters.indices.contains(chapter),
                  let href = book.chapters[chapter].href else {
                // 936 原静默 return = 空白页卡死无出口
                parent.onLoadError(book.chapters.isEmpty ? "这本书没有解析出章节，无法阅读。"
                                   : "这一章的文件缺失或损坏，无法打开。")
                return
            }
            if !FileManager.default.fileExists(atPath: book.directoryURL.appendingPathComponent(href).path) {
                parent.onLoadError("这一章的文件缺失或损坏，无法打开。")
                return
            }
            // 同一章重新加载（如切换繁简）时停在原位置；851 书签/搜索跳转强制到目标比例
            pendingRatio = forceRatio851 ?? (chapter == loadedChapter ? lastRatio : parent.startRatio)
            pendingFind = parent.findText
            pendingAnchor937 = parent.anchor937
            loadedChapter = chapter
            loading968 = true   // 968 新章真正显示（didFinish）前章界滑动不生效
            loadedConversion = parent.conversion
            nonSpine937 = false
            loadSeq937 += 1
            let seq937 = loadSeq937
            let original = book.directoryURL.appendingPathComponent(href)
            let mode937 = loadedConversion
            guard mode937 != .none else {
                wv.loadFileURL(original, allowingReadAccessTo: book.directoryURL)
                return
            }
            let conv937 = Self.convURL937(original: original, mode: mode937)
            // 937 副本失效：原文件比副本新（重导入/更新）就重新生成，原只看存在与否永远用旧副本
            if Self.isFresh937(conv: conv937, original: original) {
                wv.loadFileURL(conv937, allowingReadAccessTo: book.directoryURL)
                return
            }
            // 937 繁简副本后台生成（原主线程整章读+转换+写盘，大章打开卡一下）
            let dir937 = book.directoryURL
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let ok937 = Self.generate937(original: original, conv: conv937, mode: mode937)
                DispatchQueue.main.async {
                    guard let self, self.loadSeq937 == seq937, let wv = self.webView else { return }
                    if ok937 {
                        wv.loadFileURL(conv937, allowingReadAccessTo: dir937)
                    } else {
                        self.parent.onNotice937("繁简转换失败，已显示原文")
                        wv.loadFileURL(original, allowingReadAccessTo: dir937)
                    }
                }
            }
        }

        /// 繁简副本路径（同目录 .hans/.hant.xhtml，保证相对资源路径不变）
        static func convURL937(original: URL, mode: YUEConversionMode) -> URL {
            let suffix = mode == .toSimplified ? ".hans.xhtml" : ".hant.xhtml"
            return original.deletingLastPathComponent()
                .appendingPathComponent(original.deletingPathExtension().lastPathComponent + suffix)
        }

        static func isFresh937(conv: URL, original: URL) -> Bool {
            let fm = FileManager.default
            guard let c = (try? fm.attributesOfItem(atPath: conv.path))?[.modificationDate] as? Date,
                  let o = (try? fm.attributesOfItem(atPath: original.path))?[.modificationDate] as? Date
            else { return false }
            return c >= o
        }

        /// 后台生成繁简副本；成功 true
        static func generate937(original: URL, conv: URL, mode: YUEConversionMode) -> Bool {
            guard let data = try? Data(contentsOf: original) else { return false }
            let html = String(data: data, encoding: .utf8) ?? YUETextDecoder.decode(data).text
            let out = YUEChineseConverter.convert(html, mode: mode)
            do { try out.write(to: conv, atomically: true, encoding: .utf8); return true }
            catch { return false }
        }

        func applyStyle() {
            // 941 非 spine 页（脚注等）只注入样式、不执行 __yueGo(lastRatio)：
            // lastRatio 是正文位置，套到脚注页会把脚注滚到莫名位置
            guard let wv = webView else { return }
            appliedStyle = parent.style
            let css = parent.style.css.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "`", with: "\\`").replacingOccurrences(of: "\n", with: " ")
            let pagedJS963: String = parent.style.paged ? "true" : "false"
            let goJS963: String = nonSpine937 ? "" : "if(window.__yueGo){ requestAnimationFrame(function(){ window.__yueGo(\(lastRatio)); }); }"
            let js = """
            (function(){var m=document.querySelector('meta[name=viewport]');
            if(!m){m=document.createElement('meta');m.name='viewport';(document.head||document.documentElement).appendChild(m);}
            m.content='width=device-width,initial-scale=1,maximum-scale=1,viewport-fit=cover';
            var s=document.getElementById('yue-style');
            if(!s){s=document.createElement('style');s.id='yue-style';(document.head||document.documentElement).appendChild(s);}
            s.textContent=`\(css)`;
            window.__yuePaged=\(pagedJS963);
            \(goJS963)})();
            """
            wv.evaluateJavaScript(js, completionHandler: nil)
        }

        /// 851 渲染本章高亮（签名变才注入；改颜色/删高亮都走这里）
        func applyHighlights851(force: Bool = false) {
            guard let wv = webView, !nonSpine937 else { return }   // 937 非 spine 页不染高亮
            let sig = parent.highlights851.map { "\($0.id.uuidString)|\($0.colorHex)|\($0.text.count)" }.joined(separator: ",")
            guard force || sig != lastHLSig851 else { return }
            lastHLSig851 = sig
            let items: [[String: String]] = parent.highlights851.map { h in
                let r = Double((h.colorHex >> 16) & 0xFF) / 255
                let g = Double((h.colorHex >> 8) & 0xFF) / 255
                let b = Double(h.colorHex & 0xFF) / 255
                return ["t": h.text, "c": "rgba(\(Int(r * 255)),\(Int(g * 255)),\(Int(b * 255)),0.45)"]
            }
            guard let data = try? JSONSerialization.data(withJSONObject: items),
                  let json = String(data: data, encoding: .utf8) else { return }
            wv.evaluateJavaScript("window.__yueHL851 && window.__yueHL851(\(json))", completionHandler: nil)
        }

        /// 851 跟读：当前句高亮（底色/下划线按设置）并滚动到可见处
        func applyFollow851(force: Bool = false) {
            guard let wv = webView, !nonSpine937 else { return }   // 937 非 spine 页不跟读滚动
            let sig = parent.followText851 + "|" + parent.followStyle851.rawValue
            guard force || sig != lastFollowSig851 else { return }
            lastFollowSig851 = sig
            guard let data = try? JSONSerialization.data(withJSONObject: [parent.followText851]),
                  let json = String(data: data, encoding: .utf8) else { return }
            let style851 = parent.followStyle851 == .underline ? "underline" : "background"
            wv.evaluateJavaScript("window.__yueFollow851 && window.__yueFollow851(\(json)[0],'\(style851)')",
                                  completionHandler: nil)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            loading968 = false   // 968
            parent.onLoadError("")   // 936 加载成功清失败态（空串=无错误，见下处理）
            if !nonSpine937 { parent.onLoadSuccess941(loadedChapter) }   // 941 go 事务落账
            let ratio = pendingRatio
            let find = pendingFind
            let anchor937 = pendingAnchor937
            pendingFind = nil
            pendingAnchor937 = nil
            if !nonSpine937 { lastRatio = ratio }   // 937 非 spine 页不覆盖正文位置
            applyStyle()
            if !nonSpine937 {
                applyHighlights851(force: true)   // 851 换章/跳转后重渲染高亮与跟读（非 spine 页不染）
                applyFollow851(force: true)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                webView.evaluateJavaScript("window.__yuePostPage937 && window.__yuePostPage937()",
                                           completionHandler: nil)   // 937 页脚页码初值
                if self.nonSpine937 {
                    // 937 非 spine 页不套用正文的锚点/查找/比例定位
                } else if let anchor937, !anchor937.isEmpty {
                    // 937 跨章锚点：落到目标元素，不停章首
                    let q = (try? JSONSerialization.data(withJSONObject: [anchor937]))
                        .flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
                    webView.evaluateJavaScript("window.__yueAnchor937 && window.__yueAnchor937(\(q)[0])",
                                               completionHandler: nil)
                } else if let find, !find.isEmpty {
                    let q = find.replacingOccurrences(of: "\\", with: "").replacingOccurrences(of: "'", with: "\\'")
                    // 937 定位失败明说（原 window.find 不中静默停章首，像点了没反应）
                    webView.evaluateJavaScript(
                        "var ok937=window.find('\(q)',false,false,true);"
                        + "if(window.__yueSnap){window.__yueSnap();}"
                        + "if(!ok937 && window.__yuePost937){window.__yuePost937({type:'notice',text:'没定位到那处原文，已跳到本章开头'});}",
                        completionHandler: nil)
                } else if ratio > 0 {
                    webView.evaluateJavaScript("window.__yueGo(\(ratio))", completionHandler: nil)
                }
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            fail941(error)
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            fail941(error)
        }
        /// 941 非 spine 页加载失败回正文并明说（原弹加载失败层且「返回
        /// 正文」被它盖住，进退两难）；spine 章失败交父层回滚/明说
        private func fail941(_ error: Error) {
            loading968 = false   // 968 失败层有出口，不再靠滑动换章
            if nonSpine937 {
                nonSpine937 = false
                parent.onNonSpine937(false)
                parent.onNotice937("脚注页加载失败，已返回正文")
                if loadedChapter >= 0 { load(chapter: loadedChapter, forceRatio851: lastRatio) }
            } else {
                parent.onLoadError("这一章加载失败：\(error.localizedDescription)")
            }
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            loading968 = false   // 968
            parent.onLoadError("阅读器进程已终止，请关闭后重新打开这本书。")
        }

        // 936 原生点按/滑动（与 WebView 内部手势同时识别，链接/选字/滚动不抢）
        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        @objc func handleTap936(_ g: UITapGestureRecognizer) {
            guard let wv = webView, g.state == .ended else { return }
            let pt = g.location(in: wv)
            let frac = wv.bounds.width > 0 ? pt.x / wv.bounds.width : 0.5
            state936(x: pt.x, y: pt.y) { [weak self] st in
                guard let self, st["link"] != true, st["sel"] != true else { return }
                if frac < 0.3 { self.turn936(-1) }
                else if frac > 0.7 { self.turn936(1) }
                else { self.parent.onTapCenter() }
            }
        }

        private var panStart968: (atStart: Bool, atEnd: Bool)?
        private var panPoint968: CGPoint = .zero
        private var lastJump968: Date = .distantPast

        private func edge968() -> (atStart: Bool, atEnd: Bool) {
            guard let sv = webView?.scrollView else { return (false, false) }
            // 968 滚动模式 contentInsetAdjustmentBehavior=.always：静止 offset 是
            // -adjustedContentInset（刘海屏约 -59），原 <=2 判定在已滚下几十 pt 时
            // 仍报章首，拉回顶部就误跳上一章。按真实可滚范围判定。
            let ins = sv.adjustedContentInset
            if parent.style.paged {
                let minX = -ins.left
                let maxX = max(minX, sv.contentSize.width - sv.bounds.width + ins.right)
                return (sv.contentOffset.x <= minX + 2, sv.contentOffset.x >= maxX - 2)
            }
            let minY = -ins.top
            let maxY = max(minY, sv.contentSize.height - sv.bounds.height + ins.bottom)
            return (sv.contentOffset.y <= minY + 2, sv.contentOffset.y >= maxY - 2)
        }

        /// 968 章界跳转统一出口：快滑时 swipe 与 pan 同一触摸都会触发（原一次跳两章），
        /// 0.7 秒内同向/反向重复跳转只认第一次；换章加载中旧页滑动不跳。
        private func jumpChapter968(_ dir: Int) {
            guard !nonSpine937, !loading968 else { return }
            let now = Date()
            guard now.timeIntervalSince(lastJump968) > 0.7 else { return }
            lastJump968 = now
            if dir < 0 { parent.onPrevChapter() }
            else { parent.onReachEnd(loadedChapter); parent.onNextChapter() }
        }

        @objc func handlePan968(_ g: UIPanGestureRecognizer) {
            guard !nonSpine937 else { return }
            switch g.state {
            case .began:
                panStart968 = edge968()
                if let wv = webView { panPoint968 = g.location(in: wv) }
            case .ended:
                defer { panStart968 = nil }
                guard let start = panStart968, let wv = webView else { return }
                let t = g.translation(in: wv)
                // 968 主轴判定：斜拖/选字横移不误触发（分页认横、滚动认竖）
                let dir: Int
                if parent.style.paged {
                    guard abs(t.x) > 60, abs(t.x) > abs(t.y) * 1.2 else { return }
                    dir = t.x > 0 ? -1 : 1
                    guard (dir < 0 ? start.atStart : start.atEnd) else { return }
                } else {
                    guard abs(t.y) > 60, abs(t.y) > abs(t.x) * 1.2 else { return }
                    dir = t.y > 0 ? -1 : 1
                    guard (dir < 0 ? start.atStart : start.atEnd) else { return }
                }
                // 968 起手在链接/选字上拖动（选区手柄、长按选字）不换章，同点按避让口径
                let pt = panPoint968
                state936(x: pt.x, y: pt.y) { [weak self] st in
                    guard let self, st["link"] != true, st["sel"] != true else { return }
                    self.jumpChapter968(dir)
                }
            case .cancelled, .failed: panStart968 = nil
            default: break
            }
        }

        @objc func handleSwipe936(_ g: UISwipeGestureRecognizer) {
            // 968 同步原生 offset 判定，不走异步 JS（选字/链接避让才异步查，边状态已同步捕获）
            guard !nonSpine937, let wv = webView else { return }
            let e = edge968()
            let dir: Int
            if g.direction == .left, e.atEnd { dir = 1 }
            else if g.direction == .right, e.atStart { dir = -1 }
            else { return }
            let pt = g.location(in: wv)
            // 快滑落点压到链接不拦（滑动不会激活链接，只拦选字拖动）
            state936(x: pt.x, y: pt.y) { [weak self] st in
                guard let self, st["sel"] != true else { return }
                self.jumpChapter968(dir)
            }
        }

        private func state936(x: CGFloat, y: CGFloat, done: @escaping ([String: Bool]) -> Void) {
            webView?.evaluateJavaScript("window.__yueState936 ? window.__yueState936(\(Int(x)),\(Int(y))) : null") { result, _ in
                guard let str = result as? String, let data = str.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Bool] else {
                    // JS 还没注入（加载中/空白页）：点按直接唤工具栏，保证退出可达
                    done([:])
                    return
                }
                done(obj)
            }
        }

        private func turn936(_ dir: Int) {
            let fallback963: String = dir < 0 ? "prev" : "next"
            webView?.evaluateJavaScript("window.__yueTurn936 ? window.__yueTurn936(\(dir)) : '\(fallback963)'") { [weak self] result, _ in
                guard let self, !self.nonSpine937, !self.loading968 else { return }   // 937 非 spine 页点边只滚本页，不跳章；968 加载中旧页点边不连跳
                switch result as? String {
                case "prev": self.parent.onPrevChapter()
                case "next": self.parent.onReachEnd(self.loadedChapter); self.parent.onNextChapter()
                default: break
                }
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            // 937 链接分流：spine 章（带锚点）跳章定位 / 同章锚点原地滚 / 非 spine 页进去有返回 /
            // 外链明说确认后用系统打开（原外链与非 spine 一律静默或进去出不来）
            if action.navigationType == .linkActivated, let url = action.request.url {
                if url.isFileURL {
                    let base = parent.book.directoryURL.standardizedFileURL.path
                    var rel = url.standardizedFileURL.path.replacingOccurrences(of: base + "/", with: "")
                    // 繁简副本链接回指 .hans/.hant 文件时还原成原章 href 再匹配
                    rel = rel.replacingOccurrences(of: ".hans.xhtml", with: ".xhtml")
                             .replacingOccurrences(of: ".hant.xhtml", with: ".xhtml")
                    let fragment937 = url.fragment.flatMap { $0.removingPercentEncoding ?? $0 }
                    if let idx = parent.book.chapters.firstIndex(where: { $0.href == rel }) {
                        decisionHandler(.cancel)
                        if idx == loadedChapter && !nonSpine937 {
                            // 同章锚点：原地滚到元素，不重载整章
                            if let fragment937, !fragment937.isEmpty {
                                let q = (try? JSONSerialization.data(withJSONObject: [fragment937]))
                                    .flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
                                webView.evaluateJavaScript(
                                    "window.__yueAnchor937 && window.__yueAnchor937(\(q)[0])",
                                    completionHandler: nil)
                            }
                        } else {
                            parent.onOpenChapter(idx, fragment937)
                        }
                        return
                    }
                    // 非 spine 书内页（脚注/版权/目录页）：放行打开，亮「返回正文」，期间不写进度
                    nonSpine937 = true
                    parent.onNonSpine937(true)
                    decisionHandler(.allow)
                    return
                }
                decisionHandler(.cancel)
                if let scheme = url.scheme?.lowercased(),
                   ["http", "https", "mailto", "tel"].contains(scheme) {
                    parent.onExternalLink937(url)
                } else {
                    parent.onNotice937("这个链接无法在阅读器里打开")
                }
                return
            }
            decisionHandler(.allow)
        }

        func userContentController(_ uc: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
            switch type {
            case "notice":   // 937 JS 回报明说（如搜索定位失败）
                if let text = body["text"] as? String { parent.onNotice937(text) }
            case "tap": parent.onTapCenter()
            case "prev": parent.onPrevChapter()
            case "next":
                parent.onReachEnd(loadedChapter)
                parent.onNextChapter()
            case "scroll":
                if let pg = body["page"] as? Int, let pgs = body["pages"] as? Int {
                    parent.onPageInfo937(max(pg, 1), max(pgs, 1))   // 937 页脚页码
                }
                // 937 非 spine 页滚动不写正文进度、不触发读完
                guard !nonSpine937, loadedChapter >= 0, let ratio = body["ratio"] as? Double else { return }
                let r = min(max(ratio, 0), 1)
                lastRatio = r
                parent.onScroll(loadedChapter, r)
                if r >= 0.99 { parent.onReachEnd(loadedChapter) }
            default: break
            }
        }

        func highlightSelection() {
            webView?.evaluateJavaScript("window.getSelection().toString()") { [weak self] result, _ in
                guard let self, let text = result as? String, !text.isEmpty else { return }
                self.parent.onHighlight(self.loadedChapter, text)
                self.webView?.evaluateJavaScript("window.getSelection().removeAllRanges()", completionHandler: nil)
            }
        }
    }
}

/// 避免 WKUserContentController 强引用 Coordinator
final class YUEYueWeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ t: WKScriptMessageHandler) { target = t }
    func userContentController(_ uc: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(uc, didReceive: message)
    }
}
