// 来自「书斋」，合并进「阅」（2026-12-13）
import Foundation

/// 轻量 XML 节点。name 为去掉命名空间前缀后的本地名（小写不变）。
final class YUEXNode {
    let name: String
    let qualifiedName: String
    var attributes: [String: String]
    var children: [YUEXNode] = []
    var text: String = ""
    weak var parent: YUEXNode?

    init(name: String, qualifiedName: String, attributes: [String: String]) {
        self.name = name
        self.qualifiedName = qualifiedName
        self.attributes = attributes
    }

    /// 取属性，忽略命名空间前缀（如 "opf:role" 用 "role" 也能取到）
    func attr(_ key: String) -> String? {
        if let v = attributes[key] { return v }
        for (k, v) in attributes {
            if let i = k.firstIndex(of: ":"), k[k.index(after: i)...] == key { return v }
        }
        return nil
    }

    func child(_ name: String) -> YUEXNode? { children.first { $0.name == name } }
    func children(_ name: String) -> [YUEXNode] { children.filter { $0.name == name } }

    /// 深度优先查找第一个匹配节点
    func first(_ name: String) -> YUEXNode? {
        for c in children {
            if c.name == name { return c }
            if let f = c.first(name) { return f }
        }
        return nil
    }

    /// 深度优先查找所有匹配节点
    func all(_ name: String) -> [YUEXNode] {
        var out: [YUEXNode] = []
        for c in children {
            if c.name == name { out.append(c) }
            out.append(contentsOf: c.all(name))
        }
        return out
    }

    /// 自身及所有后代文本拼接
    var allText: String {
        children.isEmpty ? text : text + children.map(\.allText).joined()
    }

    var trimmedText: String { allText.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// 用 XMLParser 构建 XNode 树
final class YUESimpleXML: NSObject, XMLParserDelegate {
    private var root: YUEXNode?
    private var stack: [YUEXNode] = []

    static func parse(_ data: Data) -> YUEXNode? {
        let builder = YUESimpleXML()
        let parser = XMLParser(data: data)
        parser.delegate = builder
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        _ = parser.parse()
        // 即使解析中途出错，也返回已构建的部分
        return builder.root
    }

    static func parse(url: URL) -> YUEXNode? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return parse(data)
    }

    static func localName(_ qName: String) -> String {
        if let i = qName.firstIndex(of: ":") { return String(qName[qName.index(after: i)...]) }
        return qName
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let node = YUEXNode(name: Self.localName(elementName), qualifiedName: elementName, attributes: attributeDict)
        if let top = stack.last {
            node.parent = top
            top.children.append(node)
        } else if root == nil {
            root = node
        }
        stack.append(node)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        _ = stack.popLast()
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        stack.last?.text += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let s = String(data: CDATABlock, encoding: .utf8) { stack.last?.text += s }
    }
}
