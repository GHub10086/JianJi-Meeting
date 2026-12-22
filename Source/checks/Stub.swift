import Foundation
struct MeetingError: LocalizedError {
    var errorDescription: String?
    init(_ s: String) { errorDescription = s }
}
