import Foundation

/// Someone invited to the meeting.
package struct Attendee: Codable, Hashable {
    package var name: String
    package var email: String?
    package var isMe: Bool

    package init(name: String, email: String? = nil, isMe: Bool) {
        self.name = name
        self.email = email
        self.isMe = isMe
    }
}
