import Foundation

/// 依頼に添える画像。base64 の image ブロックで送る。記録には名前だけ残す（中身は書かない）
public struct ImageAttachment: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    /// `image/png` など
    public var mediaType: String
    public var data: Data

    public init(id: UUID, name: String, mediaType: String, data: Data) {
        self.id = id
        self.name = name
        self.mediaType = mediaType
        self.data = data
    }
}
