// 来自「书斋」，合并进「阅」（2026-12-13）
import Foundation

/// multipart/form-data 解析：只取带 filename 的文件部分
enum YUEMultipartParser {
    struct Part: Sendable {
        let filename: String
        let data: Data
    }

    /// 从 Content-Type 头取 boundary（支持带引号）
    static func boundary(fromContentType contentType: String) -> String? {
        for piece in contentType.split(separator: ";") {
            let kv = piece.trimmingCharacters(in: .whitespaces)
            guard kv.lowercased().hasPrefix("boundary=") else { continue }
            var value = String(kv.dropFirst("boundary=".count))
            if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            }
            return value.isEmpty ? nil : value
        }
        return nil
    }

    static func parse(body: Data, contentType: String) -> [(filename: String, data: Data)] {
        guard let b = boundary(fromContentType: contentType) else { return [] }
        return parse(body: body, boundary: b).map { ($0.filename, $0.data) }
    }

    static func parse(body: Data, boundary: String) -> [Part] {
        let body = Data(body)  // 保证索引从 0 开始
        let delimiter = Data("--\(boundary)".utf8)
        let headerEnd = Data("\r\n\r\n".utf8)
        var parts: [Part] = []

        guard var cursor = body.range(of: delimiter)?.upperBound else { return [] }
        while cursor < body.endIndex {
            // 结尾 "--"
            if body[cursor...].starts(with: Data("--".utf8)) { break }
            // 跳过分隔符后的 CRLF
            if body[cursor...].starts(with: Data("\r\n".utf8)) { cursor += 2 }
            guard let hEnd = body.range(of: headerEnd, in: cursor..<body.endIndex) else { break }
            let headerData = body[cursor..<hEnd.lowerBound]
            let contentStart = hEnd.upperBound
            guard let next = body.range(of: delimiter, in: contentStart..<body.endIndex) else { break }
            var contentEnd = next.lowerBound
            // 去掉分隔符前的 CRLF
            if contentEnd - contentStart >= 2,
               body[contentEnd - 2] == 0x0D, body[contentEnd - 1] == 0x0A { contentEnd -= 2 }

            let headers = String(data: headerData, encoding: .utf8)
                ?? String(data: headerData, encoding: .isoLatin1) ?? ""
            if let name = filename(fromHeaders: headers), !name.isEmpty {
                parts.append(Part(filename: sanitize(name), data: Data(body[contentStart..<contentEnd])))
            }
            cursor = next.upperBound
        }
        return parts
    }

    /// 解析 Content-Disposition 里的 filename*=UTF-8''... 或 filename="..."
    static func filename(fromHeaders headers: String) -> String? {
        let lines = headers.components(separatedBy: "\r\n")
        guard let disp = lines.first(where: { $0.lowercased().hasPrefix("content-disposition:") }) else { return nil }
        var plain: String?
        var extended: String?
        for raw in splitParams(disp) {
            let param = raw.trimmingCharacters(in: .whitespaces)
            let lower = param.lowercased()
            if lower.hasPrefix("filename*=") {
                var v = String(param.dropFirst("filename*=".count))
                if v.hasPrefix("\""), v.hasSuffix("\""), v.count >= 2 { v = String(v.dropFirst().dropLast()) }
                if let r = v.range(of: "''") { v = String(v[r.upperBound...]) }
                extended = v.removingPercentEncoding ?? v
            } else if lower.hasPrefix("filename=") {
                var v = String(param.dropFirst("filename=".count))
                if v.hasPrefix("\""), v.hasSuffix("\""), v.count >= 2 { v = String(v.dropFirst().dropLast()) }
                v = v.replacingOccurrences(of: "\\\"", with: "\"")
                // 部分浏览器对非 ASCII 做 %XX 编码
                if v.contains("%"), let decoded = v.removingPercentEncoding { v = decoded }
                plain = v
            }
        }
        return extended ?? plain
    }

    /// 按分号切参数，忽略引号内的分号
    private static func splitParams(_ s: String) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false
        var prev: Character = " "
        for ch in s {
            if ch == "\"" && prev != "\\" { inQuotes.toggle() }
            if ch == ";" && !inQuotes { result.append(current); current = "" } else { current.append(ch) }
            prev = ch
        }
        result.append(current)
        return result
    }

    /// 只保留最后一段路径（IE/旧浏览器会发送完整路径），去掉非法字符
    static func sanitize(_ name: String) -> String {
        let last = name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? name
        let cleaned = last.replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty || cleaned == "." || cleaned == ".." { return "untitled" }
        return cleaned
    }
}
