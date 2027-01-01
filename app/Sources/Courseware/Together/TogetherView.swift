import Contacts
import ContactsUI
import SwiftUI
import WebKit

// The Study Together page.

struct TogetherView: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var room: Room
    @AppStorage("studyName") private var name = ""
    @State private var contact = ""
    @State private var rooms = false
    @EnvironmentObject var player: Player
    @State private var picker = ContactPicker()
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                callBox.gentle(0, key: "call")
                shareBox.gentle(1, key: "share")
                if room.phase == .live {
                    inRoom
                } else {
                    DisclosureGroup(isExpanded: $rooms.animation(Ease.swap)) {
                        outside.padding(.top, 14)
                    } label: {
                        Text("Does everyone have Courseware?").font(.title3.bold()).contentShape(Rectangle()).onTapGesture {
                            withAnimation(Ease.swap) { rooms.toggle() }
                        }
                    }.gentle(2, key: "rooms")
                }
            }.padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 24).frame(maxWidth: 1000, alignment: .leading).frame(
                maxWidth: .infinity)
        }
        .pageBar("Study Together", room.phase == .live ? "Room \(room.code)" : "").onAppear {
            if room.phase != .idle || !room.joining.isEmpty { rooms = true }
        }.onChange(of: room.joining) { if !room.joining.isEmpty { rooms = true } }
    }
    private var outside: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(
                "Then no one needs to share a screen. Each of you plays the lecture on your own Mac, in full quality, and when anyone plays, pauses or skips, it happens for everyone."
            ).foregroundStyle(.secondary)
            TextField("Your name, as others will see it", text: $name).textFieldStyle(.roundedBorder).controlSize(.large).frame(
                maxWidth: 340)
            if case .ended(let why) = room.phase { Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            HStack(alignment: .top, spacing: 18) {
                card("Start a room", "You'll get a code to send.") {
                    Button("Start") { room.start(name) }.buttonStyle(.glassProminent)
                }
                card("Join a room", "Enter the code you were sent.") {
                    HStack {
                        TextField("k7mx-p3qa", text: $room.joining).textFieldStyle(.roundedBorder).font(.body.monospaced())
                            .onSubmit { room.join(room.joining, name) }
                        Button("Join") { room.join(room.joining, name) }.disabled(Room.tidy(room.joining).isEmpty)
                    }
                }
            }.disabled(room.phase == .connecting)
            if room.phase == .connecting {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Connecting")
                    Button("Cancel") { room.leave() }
                }
            }
        }.controlSize(.large)
    }
    private var inRoom: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 16) {
                Text(room.code).font(.system(size: 30 * Zoom.k, weight: .semibold, design: .monospaced)).textSelection(.enabled)
                ShareLink("Send Invite", item: room.invite)
                Button("Copy Invite") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(room.invite, forType: .string)
                }
                Spacer()
                Button(room.host ? "End Room" : "Leave") { room.leave() }
            }
            Label(
                room.people.isEmpty
                    ? "No one else is here yet. Friends need Courseware on their Mac to join."
                    : "With \(room.people.joined(separator: ", "))", systemImage: "person.2")
            if let f = room.feed {
                HStack {
                    Image(systemName: f.playing ? "play.fill" : "pause.fill")
                    Text(f.title).fontWeight(.medium).lineLimit(2)
                    Spacer()
                    if lib.lessons[f.lesson] != nil {
                        Button("Watch") { room.rejoin() }.buttonStyle(.glassProminent)
                    } else {
                        VStack(alignment: .trailing) {
                            Text("This course isn't in your library.").foregroundStyle(.secondary)
                            Button("Get More Courses") { lib.route = .store }
                        }
                    }
                }
                .padding(16).panel(10)
            } else {
                Text("Open any lecture and press play. It starts for everyone.").foregroundStyle(.secondary)
            }
        }.controlSize(.large)
    }
    private var callBox: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("1. Start a call").font(.title2.bold()).heading()
            if let c = room.call {
                HStack {
                    Label(c.host ?? "", systemImage: "video")
                    Button("Join Call") { NSWorkspace.shared.open(c) }.buttonStyle(.glassProminent)
                    Button("Remove") { room.share(call: nil) }
                }
            }
            HStack(alignment: .top, spacing: 18) {
                card("Google Meet", "Opens in your browser, with a link to send.") {
                    Button("New Meeting", systemImage: "video") { NSWorkspace.shared.open(URL(string: "https://meet.new")!) }
                        .buttonStyle(.glassProminent)
                    if room.phase == .live {
                        Button("Share Copied Link with Room", systemImage: "link") {
                            if let u = NSPasteboard.general.string(forType: .string).flatMap(Room.callLink) {
                                room.share(call: u)
                            } else {
                                NSSound.beep()
                            }
                        }.help("Copy the meeting's link in Google Meet first, then click here")
                    }
                }
                card("FaceTime", "Call someone from your contacts.") {
                    HStack {
                        TextField("Phone number or email", text: $contact).textFieldStyle(.roundedBorder)
                        Button("Choose Contact", systemImage: "person.crop.circle") { picker.show { contact = $0 } }.labelStyle(
                            .iconOnly
                        ).help("Choose from your contacts")
                    }
                    Button("Call", systemImage: "video.fill") {
                        if let a = contact.trimmingCharacters(in: .whitespaces).addingPercentEncoding(
                            withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "+@._-"))),
                            let u = URL(string: "facetime://\(a)")
                        {
                            NSWorkspace.shared.open(u)
                        }
                    }.buttonStyle(.glassProminent).disabled(contact.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }.controlSize(.large)
    }
    private var shareBox: some View {
        let l = lib.recent.first { $0.video != nil } ?? lib.courses.lazy.flatMap(\.lessons).first { $0.video != nil }
        return VStack(alignment: .leading, spacing: 14) {
            Text("2. Share the lecture").font(.title2.bold()).heading()
            if let l {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(l.title).font(.headline).lineLimit(2)
                        Text("Opens with only the lecture and slides showing, so your notes stay private.").foregroundStyle(
                            .secondary)
                    }
                    Spacer()
                    Button("Present", systemImage: "rectangle.inset.filled.and.person.filled") {
                        lib.open(l.id)
                        lib.presenting = true
                    }.buttonStyle(.glassProminent)
                }.padding(18).panel(10)
            }
            Text(
                "In Google Meet, choose Present, then Window, then Courseware, and turn on \u{201C}Also share system audio\u{201D} so everyone hears it. In FaceTime, use the screen share button and pick the Courseware window. You can present any other lecture with the button at the top of its page."
            ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.controlSize(.large)
    }
    private func card<C: View>(_ t: String, _ s: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t).font(.headline)
            Text(s).foregroundStyle(.secondary)
            c()
        }.padding(18).frame(maxWidth: .infinity, alignment: .topLeading).panel(10)
    }
}

/// Along the bottom of every page while a room is open.
struct RoomBar: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var room: Room
    var body: some View {
        HStack(spacing: 12) {
            Button {
                lib.route = .together
            } label: {
                Label(
                    room.people.isEmpty ? "Room \(room.code)" : "With \(room.people.joined(separator: ", "))",
                    systemImage: "person.2.fill"
                ).lineLimit(1)
            }.buttonStyle(.plain)
            if let f = room.feed { Text(f.title).foregroundStyle(.secondary).lineLimit(1) }
            Spacer()
            if room.feed != nil, !room.following { Button("Return to the Group") { room.rejoin() }.buttonStyle(.glassProminent) }
            if let c = room.call { Button("Join Call", systemImage: "video") { NSWorkspace.shared.open(c) } }
            Button(room.host ? "End Room" : "Leave") { room.leave() }
        }.padding(.horizontal, 18).padding(.vertical, 10).glassEffect(.regular, in: .capsule).padding(.horizontal, 16).padding(
            .bottom, 12)
    }
}

@MainActor final class ContactPicker: NSObject, @preconcurrency CNContactPickerDelegate {
    private let p = CNContactPicker()
    private var done: ((String) -> Void)?
    func show(_ f: @escaping (String) -> Void) {
        guard let v = NSApp.keyWindow?.contentView, let w = v.window else { return }
        done = f
        p.delegate = self
        p.displayedKeys = [CNContactPhoneNumbersKey, CNContactEmailAddressesKey]
        let m = v.convert(w.mouseLocationOutsideOfEventStream, from: nil)
        p.showRelative(to: NSRect(x: m.x, y: m.y, width: 1, height: 1), of: v, preferredEdge: .maxY)
    }
    func contactPicker(_ picker: CNContactPicker, didSelect c: CNContact) {
        if let a = c.phoneNumbers.first?.value.stringValue ?? c.emailAddresses.first.map({ String($0.value) }) { done?(a) }
    }
    func contactPicker(_ picker: CNContactPicker, didSelect p: CNContactProperty) {
        if let n = p.value as? CNPhoneNumber { done?(n.stringValue) } else if let s = p.value as? String { done?(s) }
    }
}
