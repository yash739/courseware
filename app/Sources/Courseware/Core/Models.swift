import Foundation
import SwiftUI

// MARK: catalog.json, written by tools/build_catalog.py

struct Course: Decodable, Identifiable {
    let id, title, term, level, about, home: String
    let number, image, site: String?
    let instructors: [String]
    let sections: [Section]
    let pages: [Page]
    var lessons: [Lesson] { sections.flatMap(\.lessons) }
}

struct Section: Decodable, Identifiable {
    let title: String
    let lessons: [Lesson]
    let when: String?
    var id: String { title + (lessons.first?.id ?? "") }
}

struct Page: Decodable, Identifiable, Hashable {
    let title, path: String
    var id: String { path }
}

struct Doc: Decodable, Identifiable, Hashable { let id, title, file, kind: String }

struct Video: Decodable {
    let youtube, url: String
    let file, captions, transcript: String?
    let start: Double
    let end: Double?
    let bytes: Int
}

struct Lesson: Decodable, Identifiable {
    let id, title, by, summary: String
    let video: Video?
    let docs: [Doc]
    let readings: [Reading]?
    let seconds: Double?
    let due, when: String?
}

struct Reading: Decodable, Hashable {
    let text: String
    let url: String?
}

struct Passage: Decodable {
    let l: String
    let d: String?
    let p: Int?
    let t: Double?
    let x: String
    let low: String
    enum Key: CodingKey { case l, d, p, t, x }
    init(from c: Decoder) throws {
        let k = try c.container(keyedBy: Key.self)
        l = try k.decode(String.self, forKey: .l)
        d = try k.decodeIfPresent(String.self, forKey: .d)
        p = try k.decodeIfPresent(Int.self, forKey: .p)
        t = try k.decodeIfPresent(Double.self, forKey: .t)
        x = try k.decode(String.self, forKey: .x)
        low = fold(x)
    }
}

/// Lower case, with every kind of dash and slash read as a space, so "put-call" finds "Put‐Call" and "put call".
func fold(_ s: String) -> String {
    var out = String.UnicodeScalarView(), gap = true
    for u in s.lowercased().unicodeScalars {
        switch u.value {
        case 0x20, 0x09, 0x0A, 0x0D, 0xA0, 0xAD, 0x2D, 0x2F, 0x2010...0x2015, 0x2212:
            if !gap {
                out.append(" ")
                gap = true
            }
        case 0x2018, 0x2019:
            out.append("'")
            gap = false
        case 0x201C, 0x201D:
            out.append("\"")
            gap = false
        default:
            out.append(u)
            gap = false
        }
    }
    return String(out)
}

struct Cue: Identifiable {
    let id: Int
    let time: Double
    let text: String
}

enum Route: Hashable {
    case home, calendar, notes, cards, work, bookmarks, together, store, course(String), lesson(String), page(Page)
}

/// Where to land inside a lesson when it's opened from a search result.
struct Target: Equatable {
    var time: Double?
    var doc: String?
    var page: Int?
}

struct Progress: Codable {
    var position = 0.0
    var done = false
    var seen = Date.distantPast
    var length: Double?
}

struct Saved: Codable {
    var lessons: [String: Progress] = [:]
    var pages: [String: Int] = [:]
    var days: [String: Double]?
    var plan: [PlanItem]?
    var recall: [String: Recall]?
    var bookmarks: [Bookmark]?
    var worked: [String]?
    var focus: [String: Int]?
    var opened: [String: Date]?
    var mine: [String]?
}  // days: seconds watched, by date

/// "45 min", "4 h 20 min", "31 h"
func span(_ s: Double) -> String {
    let m = Int((s / 60).rounded())
    return m < 60
        ? "\(max(m, 1)) min"
        : m < 600 && m % 60 >= 5 ? "\(m / 60) h \(m % 60 / 5 * 5) min" : "\(Int((Double(m) / 60).rounded())) h"
}

let spanHelp =
    "An estimate: lecture length, about two minutes a page for reading, and an hour for each problem set, case or exam."

func clock(_ s: Double) -> String {
    let n = max(0, Int(s))
    return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) : String(format: "%d:%02d", n / 60, n % 60)
}

// MARK: video files
