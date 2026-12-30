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
    var onLoadError: (String, Int) -> Void = { _, _ in }   // 936/990 带 jumpToken，旧导航失败不回滚新跳章
    var onLoadSuccess941: (Int, Int) -> Void = { _, _ in }   // 941/990 章号+jumpToken，落账比 token
    var onLoading990: (Bool, Int) -> Void = { _, _ in }   // 990 加载/定位中闩（工具栏上/下一章/滑杆禁用）
    var onHighlight: (Int, String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> YUEYueEPUBWebView {
        let config = WKWebViewConfiguration()
        // 990 H5 桥隔离世界：handler 与桥 JS 只在 defaultClient 世界，页面脚本
        // 拿不到 messageHandlers.yue、也调不到 __yue*（页面 JS 本身不关，EPUB 交互不破）
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.userContentController.add(YUEYueWeakScriptHandler(context.coordinator),
                                         contentWorld: .defaultClient, name: "yue")
        config.userContentController.addUserScript(
            WKUserScript(source: Self.bridgeJS, injectionTime: .atDocumentEnd,
                         forMainFrameOnly: true, in: .defaultClient))
        let wv = YUEYueEPUBWebView(frame: .zero, configuration: config)
        wv.isOpaque = false
        wv.navigationDelegate = context.coordinator
        wv.scrollView.contentInsetAdjustmentBehavior = .always
        wv.onHighlight = { [weak coord = context.coordinator] in coord?.highlightSelection() }
        context.coordinator.webView = wv
        context.coordinator.observeScroll990(wv)   // 990 M8/H4 原生 offset 实时记比例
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
        c.handleResize990(wv.bounds.size)   // 990 H4 横竖屏/分屏按 lastRatio 保位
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
        wv.configuration.userContentController.removeScriptMessageHandler(forName: "yue", contentWorld: .defaultClient)   // 998 编译修：标签是 contentWorld 不是 in
        coordinator.scrollObs990?.invalidate()
    }

    /// 滚动上报进度；点左右 30% 翻一屏，到顶/底再点换章；点中间呼出工具栏
    /// 1.23.271：分页时（window.__yuePaged）横向一屏一页，左右滑 / 点左右翻页，首页右滑、末页左滑换章
    static let bridgeJS = """
    (function(){
      var post=function(m){ m.c=window.__yueChapter990; m.g=window.__yueGen990;
        window.webkit.messageHandlers.yue.postMessage(m); };   // 990 H2 每条消息带章号+代次
      window.__yuePost937=post;   // 937 原生侧 JS 回报（定位失败等）
      var paged=function(){ return window.__yuePaged===true; };
      var W=function(){ return window.innerWidth; };
      var maxY=function(){ return document.documentElement.scrollHeight-window.innerHeight; };
      var maxX=function(){ return Math.max(0, document.documentElement.scrollWidth-W()); };
      // 990 M3 短章（不可滚）ratio=0 不恒 1，免误标读完/进度 100%
      // 991 分页 ratio 按页量化：当前页序/(总页-1)，首页 0、末页 1；
      // 原 scrollX/maxX 在末页被 maxX 钳偏 pad、中间页比例也偏离真实页序
      var pages991=function(){ return Math.max(1,Math.ceil(document.documentElement.scrollWidth/W())); };
      var ratio=function(){
        if(paged()){ var p=pages991(); if(p<=1) return 0;
          var i=Math.min(Math.max(Math.round(window.scrollX/W()),0),p-1); return i/(p-1); }
        var h=maxY(); return h>0?Math.min(Math.max(window.scrollY/h,0),1):0;
      };
      window.__yueRatio990=ratio;
      // 991 定位目标留 900ms：字体/图片迟到重排把位置冲偏时复位一次；
      // 用户触摸/翻页立即作废，不跟手抢位置
      var goTarget991=null;
      var go991=function(r){
        if(paged()){
          var w=W(), m=maxX(), p=pages991();
          var x=(r>=1)?m:Math.min(Math.round(r*(p-1))*w,m);
          window.scrollTo(Math.max(0,x),0);
        } else { window.scrollTo(0,(r>=1)?maxY():maxY()*Math.max(0,r)); }
      };
      window.__yueGo=function(r){
        goTarget991=r; go991(r);
        setTimeout(function(){
          if(goTarget991===r && Math.abs(ratio()-r)>0.02) go991(r);
          if(goTarget991===r) goTarget991=null;
        },900);
      };
      window.addEventListener('touchstart',function(){ goTarget991=null; },{passive:true});
      // 991 snap 目标含末页 maxX（末栏右缘贴屏、比整栏倍数少一个 pad），
      // 取离当前位置最近的合法落点，不许停半栏
      window.__yueSnap=function(){
        if(!paged()) return;
        var w=W(), m=maxX(), x=window.scrollX;
        var t=Math.min(Math.max(Math.round(x/w)*w,0),m);
        if(Math.abs(m-x)<Math.abs(t-x)) t=m;
        if(Math.abs(t-x)>1) window.scrollTo(t,0);
      };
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
      // 990 H4 resize 保位走原生 handleResize990（按 lastRatio 重定位），JS snap 会按新像素抢位，已删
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
        goTarget991=null;   // 991 跟读滚动优先于比例复位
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
        goTarget991=null;   // 991 锚点定位优先于比例复位
        var el=document.getElementById(id);
        if(!el){ var list=document.getElementsByName(id); if(list.length) el=list[0]; }
        if(!el) return false;
        el.scrollIntoView({block:'start'});
        if(window.__yueSnap) setTimeout(window.__yueSnap,60);
        setTimeout(function(){ if(window.__yuePostPage937) window.__yuePostPage937(); },320);
        return true;
      };
      window.__yueTurn936=function(dir){
        goTarget991=null;   // 991 用户翻页作废定位复位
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
        // 990 导航身份/代次/定位闩
        private var gen990 = 0                // 每次 load/进非 spine 页递增，异步回调带代次校验
        private var loadToken990 = -1         // 本次 load 对应的父层 jumpToken（落账比对）
        private var expectedNav990: WKNavigation?   // 本次 loadFileURL 返回的导航对象
        private var expectingURL990: URL?     // 本次预期加载文件（decidePolicy 放行口径）
        private var pendingNonSpineNav990 = false   // 脚注链接已放行、等 didStart 认领导航
        private var positioned990 = false     // didFinish 后定位完成才解锁翻页（M1 空窗不可操作）
        private var consumedJump990 = -1      // M4 anchor/find 已消费的 jumpToken，繁简重载不重定位
        private var lastBounds990: CGSize = .zero
        private var resizeUntil990: Date = .distantPast
        private var lastBlockNotice990: Date = .distantPast
        var scrollObs990: NSKeyValueObservation?
        private var snapWork991: DispatchWorkItem?   // 991 分页停稳吸附兜底

        init(_ p: YUEEPUBWebView) { parent = p }

        /// 990 H5 所有原生 JS 都在隔离世界执行（与桥同世界，页面脚本看不见）
        private func eval990(_ js: String, _ done: ((Any?, Error?) -> Void)? = nil) {
            // 998 编译修：隔离世界版回调是 Result<Any, Error>，转回调用方原 (Any?, Error?) 口径
            webView?.evaluateJavaScript(js, in: nil, in: .defaultClient) { result in
                switch result {
                case .success(let value): done?(value, nil)
                case .failure(let error): done?(nil, error)
                }
            }
        }

        /// 990 加载闩回报父层（异步派发：load 常在 updateUIView 内，同步改 @State 会警告/循环）
        private func notifyLoading990() {
            let loading = loading968 || !positioned990
            let token = loadToken990
            let parent990 = parent
            DispatchQueue.main.async { parent990.onLoading990(loading, token) }
        }

        /// 990 M8/H4 原生 offset 实时更新 lastRatio：翻页动画/滚动即记，
        /// 样式重排与旋转保位都用最新比例（原只靠 250ms 防抖消息，立即改样式用旧比例）
        func observeScroll990(_ wv: YUEYueEPUBWebView) {
            scrollObs990 = wv.scrollView.observe(\.contentOffset, options: [.new]) { [weak self] sv, _ in
                guard let self, self.positioned990, !self.loading968, !self.nonSpine937,
                      sv.bounds.size == self.lastBounds990, Date() > self.resizeUntil990 else { return }   // 旋转瞬间不记歪比例
                let ins = sv.adjustedContentInset
                if self.parent.style.paged {
                    let lo = -ins.left
                    let range = sv.contentSize.width - sv.bounds.width + ins.right + ins.left
                    self.lastRatio = range > 0 ? min(max((sv.contentOffset.x - lo) / range, 0), 1) : 0
                } else {
                    let lo = -ins.top
                    let range = sv.contentSize.height - sv.bounds.height + ins.bottom + ins.top
                    self.lastRatio = range > 0 ? min(max((sv.contentOffset.y - lo) / range, 0), 1) : 0
                }
                self.scheduleSnap991(sv)
            }
        }

        /// 991 分页吸附兜底：isPagingEnabled 只管拖动落点，程序滚动（点按翻页
        /// smooth、锚点/跟读 scrollIntoView）被打断或重排冲偏后会停在两栏
        /// 中间、左右文字都被切。offset 停稳 140ms 后若不在整栏落点（含末页
        /// maxX）就动画吸附过去；拖动/惯性中只顺延，不跟手抢。
        private func scheduleSnap991(_ sv: UIScrollView) {
            guard parent.style.paged, positioned990, !loading968, !nonSpine937 else { return }
            snapWork991?.cancel()
            let work991 = DispatchWorkItem { [weak self] in
                guard let self, let sv = self.webView?.scrollView,
                      self.parent.style.paged, self.positioned990,
                      !self.loading968, !self.nonSpine937,
                      sv.bounds.size == self.lastBounds990,
                      Date() > self.resizeUntil990 else { return }
                if sv.isDragging || sv.isDecelerating { self.scheduleSnap991(sv); return }
                let ins = sv.adjustedContentInset
                let pageW991 = sv.bounds.width
                guard pageW991 > 0 else { return }
                let minX991 = -ins.left
                let maxX991 = max(minX991, sv.contentSize.width - pageW991 + ins.right)
                let x991 = sv.contentOffset.x
                var target991 = min(max(minX991 + ((x991 - minX991) / pageW991).rounded() * pageW991,
                                        minX991), maxX991)
                if abs(maxX991 - x991) < abs(target991 - x991) { target991 = maxX991 }
                if abs(target991 - x991) > 1.5 {
                    sv.setContentOffset(CGPoint(x: target991, y: sv.contentOffset.y), animated: true)
                }
            }
            snapWork991 = work991
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work991)
        }

        /// 990 H4 横竖屏/分屏尺寸变化：按旋转前 lastRatio 重新定位保位（原只 JS snap 按像素吸附，位置漂移）
        func handleResize990(_ size: CGSize) {
            guard size.width > 0, size.height > 0 else { return }
            let old = lastBounds990
            lastBounds990 = size
            guard old != .zero, old != size, positioned990, !loading968, !nonSpine937 else { return }
            let saved = lastRatio
            let gen = gen990
            resizeUntil990 = Date().addingTimeInterval(0.5)
            positioned990 = false
            notifyLoading990()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, self.gen990 == gen else { return }   // 已换章：新章定位流程自管闩
                self.eval990("if(window.__yueGo){window.__yueGo(\(saved));}"
                             + "if(window.__yuePostPage937){window.__yuePostPage937();}") { [weak self] _, _ in
                    guard let self, self.gen990 == gen else { return }
                    self.positioned990 = true
                    self.notifyLoading990()
                }
            }
        }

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
            // 991 分页禁捏合缩放：zoomScale≠1 时栏宽≠屏宽，分页落点全偏、停半栏；
            // 字号走设置滑杆，分页不需要缩放。滚动模式恢复。
            sv.pinchGestureRecognizer?.isEnabled = !on
            if on, sv.zoomScale != 1 { sv.setZoomScale(1, animated: false) }
        }

        func load(chapter: Int, forceRatio851: Double? = nil) {
            let book = parent.book
            gen990 += 1
            let gen = gen990
            loadToken990 = parent.jumpToken
            positioned990 = false
            expectedNav990 = nil
            expectingURL990 = nil
            pendingNonSpineNav990 = false
            guard let wv = webView, book.chapters.indices.contains(chapter),
                  let href = book.chapters[chapter].href,
                  FileManager.default.fileExists(atPath: book.directoryURL.appendingPathComponent(href).path) else {
                // 936 原静默 return = 空白页卡死无出口；990 M5 不在 updateUIView 同步改父层状态：
                // 先落 loadedChapter 防 updateUIView 反复重试 load、清 loading 闩，错误异步回报（带 token）
                loadedChapter = chapter
                loadedConversion = parent.conversion
                nonSpine937 = false
                loading968 = false
                pendingFind = nil
                pendingAnchor937 = nil
                let msg = book.chapters.isEmpty ? "这本书没有解析出章节，无法阅读。"
                                                : "这一章的文件缺失或损坏，无法打开。"
                let token = loadToken990
                let parent990 = parent
                DispatchQueue.main.async {
                    parent990.onLoading990(false, token)
                    parent990.onLoadError(msg, token)
                }
                return
            }
            // 同一章重新加载（如切换繁简）时停在原位置；851 书签/搜索跳转强制到目标比例
            pendingRatio = forceRatio851 ?? (chapter == loadedChapter ? lastRatio : parent.startRatio)
            // 990 M4 anchor/find 只消费一次：同 jumpToken 的繁简/样式重载不再重定位、不再报定位失败
            if parent.jumpToken != consumedJump990 {
                pendingFind = parent.findText
                pendingAnchor937 = parent.anchor937
            } else {
                pendingFind = nil
                pendingAnchor937 = nil
            }
            loadedChapter = chapter
            loading968 = true   // 968 新章真正显示并定位（positioned990）前章界滑动/点边不生效
            loadedConversion = parent.conversion
            nonSpine937 = false
            loadSeq937 += 1
            let seq937 = loadSeq937
            notifyLoading990()
            let original = book.directoryURL.appendingPathComponent(href)
            let mode937 = loadedConversion
            guard mode937 != .none else {
                expectingURL990 = original
                expectedNav990 = wv.loadFileURL(original, allowingReadAccessTo: book.directoryURL)
                return
            }
            let conv937 = Self.convURL937(original: original, mode: mode937)
            // 937 副本失效：原文件比副本新（重导入/更新）就重新生成，原只看存在与否永远用旧副本
            if Self.isFresh937(conv: conv937, original: original) {
                expectingURL990 = conv937
                expectedNav990 = wv.loadFileURL(conv937, allowingReadAccessTo: book.directoryURL)
                return
            }
            // 937 繁简副本后台生成（原主线程整章读+转换+写盘，大章打开卡一下）
            let dir937 = book.directoryURL
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let ok937 = Self.generate937(original: original, conv: conv937, mode: mode937)
                DispatchQueue.main.async {
                    // 990 H1 代次+序号双校验：期间进了脚注页/换了章，过期副本不许拽走当前页
                    guard let self, self.loadSeq937 == seq937, self.gen990 == gen,
                          !self.nonSpine937, let wv = self.webView else { return }
                    if ok937 {
                        self.expectingURL990 = conv937
                        self.expectedNav990 = wv.loadFileURL(conv937, allowingReadAccessTo: dir937)
                    } else {
                        self.parent.onNotice937("繁简转换失败，已显示原文")
                        self.expectingURL990 = original
                        self.expectedNav990 = wv.loadFileURL(original, allowingReadAccessTo: dir937)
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
            guard webView != nil else { return }
            appliedStyle = parent.style
            let css = parent.style.css.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "`", with: "\\`").replacingOccurrences(of: "\n", with: " ")
            let pagedJS963: String = parent.style.paged ? "true" : "false"
            // 990 M1 定位完成前样式注入不执行 __yueGo（旧页/未定位页不被比例拽走）；定位后用 KVO 最新 lastRatio（M8）
            let goJS963: String = (nonSpine937 || !positioned990) ? ""
                : "if(window.__yueGo){ requestAnimationFrame(function(){ window.__yueGo(\(lastRatio)); }); }"
            let js = """
            (function(){var m=document.querySelector('meta[name=viewport]');
            if(!m){m=document.createElement('meta');m.name='viewport';(document.head||document.documentElement).appendChild(m);}
            m.content='width=device-width,initial-scale=1,maximum-scale=1,viewport-fit=cover';
            var s=document.getElementById('yue-style');
            if(!s){s=document.createElement('style');s.id='yue-style';(document.head||document.documentElement).appendChild(s);}
            s.textContent=`\(css)`;
            window.__yuePaged=\(pagedJS963);
            window.__yueChapter990=\(loadedChapter);window.__yueGen990=\(gen990);
            \(goJS963)})();
            """
            eval990(js)
        }

        /// 851 渲染本章高亮（签名变才注入；改颜色/删高亮都走这里）
        func applyHighlights851(force: Bool = false) {
            guard webView != nil, !nonSpine937 else { return }   // 937 非 spine 页不染高亮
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
            eval990("window.__yueHL851 && window.__yueHL851(\(json))")
        }

        /// 851 跟读：当前句高亮（底色/下划线按设置）并滚动到可见处
        func applyFollow851(force: Bool = false) {
            guard webView != nil, !nonSpine937 else { return }   // 937 非 spine 页不跟读滚动
            let sig = parent.followText851 + "|" + parent.followStyle851.rawValue
            guard force || sig != lastFollowSig851 else { return }
            lastFollowSig851 = sig
            guard let data = try? JSONSerialization.data(withJSONObject: [parent.followText851]),
                  let json = String(data: data, encoding: .utf8) else { return }
            let style851 = parent.followStyle851 == .underline ? "underline" : "background"
            eval990("window.__yueFollow851 && window.__yueFollow851(\(json)[0],'\(style851)')")
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            // 990 H1 脚注链接放行后认领导航对象，之后 didFinish/didFail 按身份校验
            if pendingNonSpineNav990 {
                pendingNonSpineNav990 = false
                expectedNav990 = navigation
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            // 990 H1 导航身份校验：旧导航（已被新 load 取代）完成不落账、不清闩、不定位
            if let expected = expectedNav990, navigation !== expected { return }
            if expectedNav990 == nil {
                // loadFileURL 偶返 nil 时按预期文件路径认领，别的导航不落账
                guard pendingNonSpineNav990 || (expectingURL990 != nil
                        && webView.url?.standardizedFileURL.path == expectingURL990?.standardizedFileURL.path)
                else { return }
            }
            expectedNav990 = nil
            pendingNonSpineNav990 = false
            let gen = gen990
            let token = loadToken990
            if !nonSpine937 {
                parent.onLoadError("", token)   // 936 加载成功清失败态（空串=无错误）
                parent.onLoadSuccess941(loadedChapter, token)   // 941/990 落账比 token
            }
            let ratio = pendingRatio
            let find = pendingFind
            let anchor937 = pendingAnchor937
            pendingFind = nil
            pendingAnchor937 = nil
            consumedJump990 = token   // 990 M4 本次 anchor/find 已消费，清掉不带进后续重载
            if !nonSpine937 { lastRatio = ratio }   // 937 非 spine 页不覆盖正文位置
            applyStyle()   // 注入样式+章号/代次；positioned 前不 __yueGo（M1）
            if !nonSpine937 {
                applyHighlights851(force: true)   // 851 换章/跳转后重渲染高亮与跟读（非 spine 页不染）
                applyFollow851(force: true)
            }
            // 990 M1 didFinish→定位空窗保持 loading 闩：点边/滑动/工具栏换章都不可操作，
            // 定位 JS 完成才解锁；代次变了（期间又换章）旧定位不执行
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                guard let self, self.gen990 == gen else { return }
                let unlock990: () -> Void = { [weak self] in
                    guard let self, self.gen990 == gen else { return }
                    self.loading968 = false
                    self.positioned990 = true
                    self.notifyLoading990()
                    self.eval990("window.__yuePostPage937 && window.__yuePostPage937()")   // 页脚页码初值
                }
                if self.nonSpine937 {
                    unlock990()   // 937 非 spine 页不套用正文的锚点/查找/比例定位
                } else if let anchor937, !anchor937.isEmpty {
                    // 937/990 M4 跨章锚点：落到目标元素；锚点不存在明说，不静默停章首
                    let q = (try? JSONSerialization.data(withJSONObject: [anchor937]))
                        .flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
                    self.eval990("window.__yueAnchor937 ? window.__yueAnchor937(\(q)[0]) : false") { [weak self] result, _ in
                        if (result as? Bool) != true {
                            self?.parent.onNotice937("没定位到那处原文，已跳到本章开头")
                        }
                        unlock990()
                    }
                } else if let find, !find.isEmpty {
                    // 990 M4 查找词 JSON 转义（原手动删反斜杠/转引号，含换行/引号会 JS 语法错静默失效）
                    let q = (try? JSONSerialization.data(withJSONObject: [find]))
                        .flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
                    self.eval990("var ok937=window.find(\(q)[0],false,false,true);"
                                 + "if(window.__yueSnap){window.__yueSnap();} ok937;") { [weak self] result, _ in
                        if (result as? Bool) != true {
                            self?.parent.onNotice937("没定位到那处原文，已跳到本章开头")
                        }
                        unlock990()
                    }
                } else if ratio > 0 {
                    self.eval990("window.__yueGo && window.__yueGo(\(ratio))") { _, _ in unlock990() }
                } else {
                    unlock990()
                }
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            fail941(error, navigation)
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            fail941(error, navigation)
        }
        /// 941 非 spine 页加载失败回正文并明说（原弹加载失败层且「返回
        /// 正文」被它盖住，进退两难）；spine 章失败交父层回滚/明说
        private func fail941(_ error: Error, _ navigation: WKNavigation?) {
            // 990 H1 NSURLErrorCancelled(-999) 是被新导航取代的正常取消，不报错、不回滚、不清新闩
            if (error as NSError).code == NSURLErrorCancelled { return }
            if let expected = expectedNav990, let navigation, navigation !== expected { return }
            expectedNav990 = nil
            pendingNonSpineNav990 = false
            loading968 = false
            positioned990 = false
            if nonSpine937 {
                nonSpine937 = false
                parent.onNonSpine937(false)
                parent.onNotice937("脚注页加载失败，已返回正文")
                if loadedChapter >= 0 { load(chapter: loadedChapter, forceRatio851: lastRatio) }
            } else {
                notifyLoading990()
                parent.onLoadError("这一章加载失败：\(error.localizedDescription)", loadToken990)
            }
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            gen990 += 1   // 990 旧页一切异步回调作废
            expectedNav990 = nil
            loading968 = false
            positioned990 = false
            notifyLoading990()
            parent.onLoadError("阅读器进程已终止，请关闭后重新打开这本书。", loadToken990)
        }

        // 936 原生点按/滑动（与 WebView 内部手势同时识别，链接/选字/滚动不抢）
        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        @objc func handleTap936(_ g: UITapGestureRecognizer) {
            guard let wv = webView, g.state == .ended else { return }
            // 990 M1 加载/定位空窗点按只唤工具栏（退出可达），不执行旧页翻页
            guard positioned990, !loading968 else { parent.onTapCenter(); return }
            let pt = g.location(in: wv)
            let frac = wv.bounds.width > 0 ? pt.x / wv.bounds.width : 0.5
            let gen = gen990
            state936(x: pt.x, y: pt.y) { [weak self] st in
                guard let self, self.gen990 == gen, self.positioned990,
                      st["link"] != true, st["sel"] != true else { return }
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
            guard !nonSpine937, !loading968, positioned990 else { return }
            // 990 M6 首章往前是纯无-op：不写去重时间戳，免挡紧接着的反向真跳转；
            // 末章往后仍报读完（短末章靠它标完，父层防重复记账），同样不占去重窗
            if dir < 0, loadedChapter <= 0 { return }
            if dir > 0, loadedChapter >= parent.book.chapters.count - 1 {
                parent.onReachEnd(loadedChapter); parent.onNextChapter(); return
            }
            let now = Date()
            guard now.timeIntervalSince(lastJump968) > 0.7 else { return }
            lastJump968 = now
            if dir < 0 { parent.onPrevChapter() }
            else { parent.onReachEnd(loadedChapter); parent.onNextChapter() }
        }

        @objc func handlePan968(_ g: UIPanGestureRecognizer) {
            guard !nonSpine937, positioned990, !loading968 else { return }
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
                let gen = gen990   // 990 H3 异步回调带代次，期间换章不拿旧判定跳新章
                state936(x: pt.x, y: pt.y) { [weak self] st in
                    guard let self, self.gen990 == gen,
                          st["link"] != true, st["sel"] != true else { return }
                    self.jumpChapter968(dir)
                }
            case .cancelled, .failed: panStart968 = nil
            default: break
            }
        }

        @objc func handleSwipe936(_ g: UISwipeGestureRecognizer) {
            // 968 同步原生 offset 判定，不走异步 JS（选字/链接避让才异步查，边状态已同步捕获）
            guard !nonSpine937, positioned990, !loading968, let wv = webView else { return }
            let e = edge968()
            let dir: Int
            if g.direction == .left, e.atEnd { dir = 1 }
            else if g.direction == .right, e.atStart { dir = -1 }
            else { return }
            let pt = g.location(in: wv)
            // 快滑落点压到链接不拦（滑动不会激活链接，只拦选字拖动）
            let gen = gen990
            state936(x: pt.x, y: pt.y) { [weak self] st in
                guard let self, self.gen990 == gen, st["sel"] != true else { return }
                self.jumpChapter968(dir)
            }
        }

        private func state936(x: CGFloat, y: CGFloat, done: @escaping ([String: Bool]) -> Void) {
            eval990("window.__yueState936 ? window.__yueState936(\(Int(x)),\(Int(y))) : null") { result, _ in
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
            guard positioned990, !loading968 else { return }   // 990 M1 定位前不执行旧页翻页
            let fallback963: String = dir < 0 ? "prev" : "next"
            let gen = gen990
            eval990("window.__yueTurn936 ? window.__yueTurn936(\(dir)) : '\(fallback963)'") { [weak self] result, _ in
                // 990 H3 点按换章走 jumpChapter968 统一去重+加载守卫（原直调父层绕过去重窗，
                // 与 pan/swipe 同触摸可连跳）；代次变了旧结果作废
                guard let self, self.gen990 == gen, !self.nonSpine937,
                      !self.loading968, self.positioned990 else { return }
                switch result as? String {
                case "prev": self.jumpChapter968(-1)
                case "next": self.jumpChapter968(1)
                default: break
                }
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            // 937 链接分流：spine 章（带锚点）跳章定位 / 同章锚点原地滚 / 非 spine 页进去有返回 /
            // 外链明说确认后用系统打开（原外链与非 spine 一律静默或进去出不来）
            // 990 H5 非链接导航（脚本 location/meta refresh/form）只放行本次预期文件，
            // 跳外站/跳书内别页一律拦截明说；子框架只放行书内文件
            let url = action.request.url
            let base = parent.book.directoryURL.standardizedFileURL.path
            func insideBook990(_ u: URL) -> Bool {
                u.isFileURL && u.standardizedFileURL.path.hasPrefix(base + "/")
            }
            if action.targetFrame?.isMainFrame == false {
                decisionHandler(url.map(insideBook990) == true || url?.absoluteString == "about:blank"
                                ? .allow : .cancel)
                return
            }
            guard action.navigationType == .linkActivated, let url else {
                if let url, url.absoluteString == "about:blank" { decisionHandler(.allow); return }
                if action.navigationType == .other, let url, let expecting = expectingURL990,
                   url.standardizedFileURL.path == expecting.standardizedFileURL.path {
                    decisionHandler(.allow); return   // 本次 loadFileURL 本身（含同页 #锚点）
                }
                decisionHandler(.cancel)   // 脚本 location/meta/form/reload/backForward 一律拦
                if Date().timeIntervalSince(lastBlockNotice990) > 3 {
                    lastBlockNotice990 = Date()
                    parent.onNotice937("已拦截页面内的跳转")
                }
                return
            }
            // 990 H1/M1 加载/定位中点链接不拽走（旧页链接/脚注都等定位完成）
            guard positioned990, !loading968 else { decisionHandler(.cancel); return }
            if url.isFileURL {
                guard insideBook990(url) else {
                    decisionHandler(.cancel)
                    parent.onNotice937("这个链接指向书外文件，无法在阅读器里打开")
                    return
                }
                var rel = url.standardizedFileURL.path.replacingOccurrences(of: base + "/", with: "")
                // 繁简副本链接回指 .hans/.hant 文件时还原成原章 href 再匹配
                rel = rel.replacingOccurrences(of: ".hans.xhtml", with: ".xhtml")
                         .replacingOccurrences(of: ".hant.xhtml", with: ".xhtml")
                let fragment937 = url.fragment.flatMap { $0.removingPercentEncoding ?? $0 }
                if let idx = parent.book.chapters.firstIndex(where: { $0.href == rel }) {
                    decisionHandler(.cancel)
                    if idx == loadedChapter && !nonSpine937 {
                        // 同章锚点：原地滚到元素，不重载整章；990 M4 锚点不存在明说
                        if let fragment937, !fragment937.isEmpty {
                            let q = (try? JSONSerialization.data(withJSONObject: [fragment937]))
                                .flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
                            eval990("window.__yueAnchor937 ? window.__yueAnchor937(\(q)[0]) : false") { [weak self] result, _ in
                                if (result as? Bool) != true {
                                    self?.parent.onNotice937("没定位到那处原文")
                                }
                            }
                        }
                    } else {
                        parent.onOpenChapter(idx, fragment937)
                    }
                    return
                }
                // 非 spine 书内页（脚注/版权/目录页）：放行打开，亮「返回正文」，期间不写进度。
                // 990 H1 递增代次+繁简序号：后台副本生成/旧页防抖消息不许把脚注页拽走
                gen990 += 1
                loadSeq937 += 1
                nonSpine937 = true
                positioned990 = false
                loading968 = true
                expectedNav990 = nil
                expectingURL990 = url
                pendingNonSpineNav990 = true
                parent.onNonSpine937(true)
                notifyLoading990()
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
        }

        func userContentController(_ uc: WKUserContentController, didReceive message: WKScriptMessage) {
            // 990 H5 来源校验：只认主框架+隔离世界+书内文件页面发来的消息
            guard message.frameInfo.isMainFrame, message.world == .defaultClient,
                  let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
            if let src = message.frameInfo.request.url, src.absoluteString != "about:blank" {
                guard src.isFileURL,
                      src.standardizedFileURL.path.hasPrefix(
                        parent.book.directoryURL.standardizedFileURL.path + "/") else { return }
            }
            // 990 H2 章号+代次校验：旧章防抖 scroll/notice 不写新章（桥从不发送的 tap/prev/next 已删接受）
            guard (body["c"] as? Int) == loadedChapter, (body["g"] as? Int) == gen990 else { return }
            switch type {
            case "notice":   // 937 JS 回报明说（如搜索定位失败）
                if let text = body["text"] as? String { parent.onNotice937(text) }
            case "scroll":
                guard !nonSpine937, positioned990, !loading968 else { return }   // 定位前/脚注页不写进度
                if let pg = body["page"] as? Int, let pgs = body["pages"] as? Int {
                    parent.onPageInfo937(max(pg, 1), max(pgs, 1))   // 937 页脚页码
                }
                guard loadedChapter >= 0, let ratio = body["ratio"] as? Double else { return }
                let r = min(max(ratio, 0), 1)
                lastRatio = r
                parent.onScroll(loadedChapter, r)
                if r >= 0.99 { parent.onReachEnd(loadedChapter) }
            default: break
            }
        }

        func highlightSelection() {
            // 990 M7 高亮记账章号校验：脚注页/加载中不记，异步回调比代次+章号
            guard !nonSpine937, positioned990, !loading968, loadedChapter >= 0 else { return }
            let gen = gen990
            let chapter = loadedChapter
            eval990("window.getSelection().toString()") { [weak self] result, _ in
                guard let self, self.gen990 == gen, self.loadedChapter == chapter,
                      !self.nonSpine937, let text = result as? String, !text.isEmpty else { return }
                self.parent.onHighlight(chapter, text)
                self.eval990("window.getSelection().removeAllRanges()")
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
