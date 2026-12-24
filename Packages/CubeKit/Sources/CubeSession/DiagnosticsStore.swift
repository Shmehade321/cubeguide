import Foundation

/// Privacy-safe local diagnostic event (no personal data, no camera images).
public struct DiagnosticRecord: Codable, Equatable, Sendable, Identifiable {
  public enum Category: String, Codable, Equatable, Sendable {
    case solver, storage, camera, guidance
  }

  public let id: UUID
  public let timestamp: Date
  public let category: Category
  public let code: String
  public let summary: String

  public init(
    id: UUID = UUID(),
    timestamp: Date = Date(),
    category: Category,
    code: String,
    summary: String
  ) {
    self.id = id
    self.timestamp = timestamp
    self.category = category
    self.code = Self.utf8Prefix(code, maxBytes: 64)
    self.summary = Self.utf8Prefix(summary, maxBytes: 240)
  }

  private static func utf8Prefix(_ value: String, maxBytes: Int) -> String {
    guard value.utf8.count > maxBytes else { return value }
    var result = ""
    var bytes = 0
    for scalar in value.unicodeScalars {
      let len = scalar.utf8.count
      if bytes + len > maxBytes { break }
      result.unicodeScalars.append(scalar)
      bytes += len
    }
    return result
  }
}

/// Bounded local diagnostics archive: at most 20 records and at most 1 MiB encoded.
public enum DiagnosticsArchive {
  public static let maximumRecords = 20
  public static let maximumBytes = 1024 * 1024

  private struct Payload: Codable {
    let records: [DiagnosticRecord]
  }

  public static func bounded(_ records: [DiagnosticRecord]) -> [DiagnosticRecord] {
    if records.count <= maximumRecords { return records }
    return Array(records.suffix(maximumRecords))
  }

  public static func encode(_ records: [DiagnosticRecord], maximumBytes limit: Int = maximumBytes)
    throws -> Data
  {
    var trimmed = bounded(records)
    while true {
      do {
        return try CheckedArchive.encode(Payload(records: trimmed), maximumBytes: limit)
      } catch ArchiveError.sizeLimit {
        guard !trimmed.isEmpty else { throw ArchiveError.sizeLimit }
        trimmed.removeFirst()
      }
    }
  }

  public static func decode(_ data: Data) throws -> [DiagnosticRecord] {
    guard data.count <= maximumBytes else { throw ArchiveError.sizeLimit }
    let payload = try CheckedArchive.decode(Payload.self, from: data, maximumBytes: maximumBytes)
    guard payload.records.count <= maximumRecords else { throw ArchiveError.invalidProgress }
    return payload.records
  }
}
