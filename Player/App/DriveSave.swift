import Foundation

// MARK: - 1.23.230 字幕 / 歌词存回网盘（单独通道：失败只记日志，不影响播放）
// 在线搜到的、AI 翻译的字幕存成「视频同名.<标记>.<扩展名>」，在线找到的歌词存成「歌曲同名.lrc」，放在原文件旁边，
// 换设备或重扫时当外挂字幕 / 同名歌词读到。同名文件已在就不覆盖。
// 能写：SMB、WebDAV、CloudDrive2、115、阿里、百度、123、OneDrive、Dropbox、Box、pCloud、Yandex。
// 只存本机：夸克、光鸭、Emby/Jellyfin、分享链接、本机文件；id 型网盘在 1.23.230 之前扫描的文件不知道所在文件夹，重扫后才能写。
enum DriveSave {
    static let writable: Set<SourceKind> = CloudSync.kinds.union([.smb, .webdav, .cd2, .pan115])

    static func subtitle(_ s: MediaSource, video: RemoteFile, local: URL, tag: String) {
        guard writable.contains(s.kind), let d = try? Data(contentsOf: local), !d.isEmpty else { return }
        var ext = local.pathExtension.lowercased()
        if !FileKinds.subtitle.contains(ext) { ext = "srt" }
        put(s, beside: video, name: video.baseName + "." + tag + "." + ext, data: d)
    }

    static func lyrics(_ s: MediaSource, song: RemoteFile, text: String) {
        guard writable.contains(s.kind), !text.trimmed.isEmpty else { return }
        put(s, beside: song, name: song.baseName + ".lrc", data: Data(text.utf8))
    }

    /// The folder the file sits in, the way that drive's list / upload expects it.
    static func parent(_ s: MediaSource, _ f: RemoteFile) -> RemoteFile? {
        switch s.kind {
        case .smb, .webdav, .cd2, .baidu, .dropbox, .yandex:
            let p = (f.path as NSString).deletingLastPathComponent
            if p.isEmpty || (s.kind == .dropbox && p == "/") || (s.kind == .smb && p.split(separator: "/").isEmpty) { return nil }
            return RemoteFile(id: p, name: "", path: p, isDir: true)
        default:
            guard let pid = f.meta["pid"], !pid.isEmpty else { return nil }
            var d = RemoteFile(id: pid, name: "", path: pid, isDir: true)
            if let drive = f.meta["drive"] { d.meta["drive"] = drive }
            return d
        }
    }

    private static func put(_ s: MediaSource, beside f: RemoteFile, name: String, data: Data) {
        guard s.isLoggedIn || [.smb, .webdav, .cd2].contains(s.kind), let dir = parent(s, f) else { return }
        Task { @MainActor in
            let p = SourceStore.shared.provider(for: s)
            do {
                // 888 列目录失败绝不能当空目录继续上传：同名已在会被覆盖（违背文件头
                // 「同名文件已在就不覆盖」）。查不清就放弃这次回存，只记日志。
                let existing: [RemoteFile]
                do {
                    existing = try await p.list(dir)
                } catch {
                    MPVLog.write("drive save skipped (list failed, not overwriting): \(s.kind.rawValue) \(name): \(error.localizedDescription)")
                    return
                }
                if existing.contains(where: { $0.name.lowercased() == name.lowercased() }) { return }
                switch s.kind {
                case .webdav, .cd2:
                    guard let w = p as? WebDAVProvider else { return }
                    try await w.putFile(dir.path + "/" + name, data)
                case .smb:
                    guard let m = p as? SMBProvider else { return }
                    try await m.putFile(dir.path + "/" + name, data)
                case .pan115:
                    try await Pan115SyncIO.upload(s, name: name, data, cid: dir.path)
                default:
                    guard let o = CloudSync.ops(s, p) else { return }
                    try await o.upload(name, data, into: dir)
                }
                MPVLog.write("drive save ok: \(s.kind.rawValue) \(name)")
            } catch {
                MPVLog.write("drive save failed: \(s.kind.rawValue) \(name): \(error.localizedDescription)")
            }
        }
    }
}
