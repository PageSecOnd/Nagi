import Foundation
import UniformTypeIdentifiers

enum Classification {
    static func category(_ name:String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        if ["ipa","apk","app","dmg","exe","pkg"].contains(ext) { return "应用" }
        let t = UTType(filenameExtension:ext) ?? .data
        if t.conforms(to:.image) { return "图片" }
        if t.conforms(to:.movie) { return "视频" }
        if t.conforms(to:.audio) { return "音频" }
        if t.conforms(to:.archive) || ["rar","7z","gz","xz","tar"].contains(ext) { return "压缩包" }
        if t.conforms(to:.text) || t.conforms(to:.pdf) || ["docx","xlsx","pptx"].contains(ext) { return "文档" }
        return "其他"
    }
}
extension Download {
    var category:String { Classification.category(name) }
}
