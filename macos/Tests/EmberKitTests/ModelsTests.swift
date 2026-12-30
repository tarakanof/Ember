import Testing
import Foundation
@testable import EmberKit

struct ModelsTests {
    @Test func decodesSessionWithOptionalPointers() throws {
        let json = #"{"source":"mbp","tool":"claude","session":"s1","state":"running","message":"","context_pct":42,"context_number":true,"updated_at":"2026-05-29T12:00:00Z"}"#
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let s = try dec.decode(Session.self, from: Data(json.utf8))
        #expect(s.source == "mbp")
        #expect(s.contextPct == 42)
        #expect(s.rateWindowPct == nil)
        #expect(s.contextNumber)
        #expect(s.activity == "")
    }

    @Test func usageConfigThresholdDecodesWithOlderServerDefault() throws {
        let old = #"{"usage_widget":true,"usage_per_model":false,"limit_alarm":true}"#
        let cfg = try JSONDecoder().decode(UsageConfig.self, from: Data(old.utf8))
        #expect(cfg.usageThresholdPct == 60)

        let new = #"{"usage_widget":true,"usage_per_model":false,"limit_alarm":true,"usage_threshold_pct":75}"#
        let cfg2 = try JSONDecoder().decode(UsageConfig.self, from: Data(new.utf8))
        #expect(cfg2.usageThresholdPct == 75)
    }

    @Test func testMeetingsConfigDecodesFull() throws {
        let json = #"{"enabled":false,"tile_lead_minutes":30,"popup_lead_minutes":5,"chime":false,"ics_urls_configured":2}"#
        let cfg = try JSONDecoder().decode(MeetingsConfig.self, from: Data(json.utf8))
        #expect(cfg.enabled == false)
        #expect(cfg.tileLeadMinutes == 30)
        #expect(cfg.popupLeadMinutes == 5)
        #expect(cfg.chime == false)
        #expect(cfg.icsUrlsConfigured == 2)
    }

    @Test func testMeetingsConfigDecodesPartial() throws {
        let json = #"{}"#
        let cfg = try JSONDecoder().decode(MeetingsConfig.self, from: Data(json.utf8))
        #expect(cfg.enabled == true)
        #expect(cfg.tileLeadMinutes == 60)
        #expect(cfg.popupLeadMinutes == 2)
        #expect(cfg.chime == true)
        #expect(cfg.icsUrlsConfigured == 0)
    }

    @Test func testMeetingsStateDecodes() throws {
        let json = #"{"upcoming":[{"title":"STANDUP","start":"2026-06-12T09:30:00Z"}],"fetched_at":"2026-06-12T09:00:00Z"}"#
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let state = try dec.decode(MeetingsState.self, from: Data(json.utf8))
        #expect(state.upcoming.count == 1)
        #expect(state.upcoming[0].title == "STANDUP")
        #expect(state.upcoming[0].start.timeIntervalSince1970 > 0)
        #expect(state.fetchedAt != nil)
    }

    @Test func testMeetingsStateItemUID() throws {
        let json = #"""
        {"upcoming":[
          {"uid":"alpha@feed1","title":"STANDUP","start":"2026-06-12T09:30:00Z"},
          {"uid":"beta@feed2","title":"STANDUP","start":"2026-06-12T09:30:00Z"}
        ],"fetched_at":"2026-06-12T09:00:00Z"}
        """#
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let state = try dec.decode(MeetingsState.self, from: Data(json.utf8))
        #expect(state.upcoming.count == 2)
        #expect(state.upcoming[0].uid == "alpha@feed1")
        #expect(state.upcoming[1].uid == "beta@feed2")
        #expect(state.upcoming[0].id != state.upcoming[1].id)
    }

    @Test func testMeetingsStateItemUIDOlderServer() throws {
        let json = #"{"upcoming":[{"title":"STANDUP","start":"2026-06-12T09:30:00Z"}]}"#
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let state = try dec.decode(MeetingsState.self, from: Data(json.utf8))
        #expect(state.upcoming.count == 1)
        #expect(state.upcoming[0].uid == "")
        #expect(!state.upcoming[0].id.isEmpty)
    }

    @Test func quietConfigRoundTripAndDefaults() throws {
        let def = QuietConfig()
        #expect(!def.enabled)
        #expect(def.start == "22:00")
        #expect(def.end == "08:00")

        let cfg = QuietConfig(enabled: true, start: "23:30", end: "07:15")
        let data = try JSONEncoder().encode(cfg)
        let obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(obj["enabled"] as? Bool == true)
        #expect(obj["start"] as? String == "23:30")
        #expect(obj["end"] as? String == "07:15")
        #expect(try JSONDecoder().decode(QuietConfig.self, from: data) == cfg)
    }
}
