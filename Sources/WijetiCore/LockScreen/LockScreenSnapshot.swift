import Foundation

/// What the lock surface draws, in the one value both the live overlay and the studio's preview
/// render. Keeping it out of the AppKit layer means the studio is drawn by the same code as the
/// lock screen rather than by a look-alike.
public struct BatterySnapshot: Equatable, Sendable {
    public var percent: Int
    public var isCharging: Bool

    public init(percent: Int, isCharging: Bool) {
        self.percent = percent
        self.isCharging = isCharging
    }
}

public struct LockScreenSnapshot: Equatable, Sendable {
    public var date: String
    /// Events and holidays already merged, soonest first.
    public var rows: [LockScreenRow]
    public var glances: [LockScreenGlance]
    public var nowPlaying: NowPlayingSnapshot?
    public var weather: WeatherSnapshot?
    public var battery: BatterySnapshot?
    /// The soonest real event, for the countdown card. A holiday is not something that starts in
    /// twenty minutes, so it is only used when nothing else is coming.
    public var nextEvent: LockScreenRow?

    public init(
        date: String = "",
        rows: [LockScreenRow] = [],
        glances: [LockScreenGlance] = [],
        nowPlaying: NowPlayingSnapshot? = nil,
        weather: WeatherSnapshot? = nil,
        battery: BatterySnapshot? = nil,
        nextEvent: LockScreenRow? = nil
    ) {
        self.date = date
        self.rows = rows
        self.glances = glances
        self.nowPlaying = nowPlaying
        self.weather = weather
        self.battery = battery
        self.nextEvent = nextEvent
    }

    /// The first row that is a real calendar event rather than a computed holiday, falling back to
    /// the soonest holiday when that is all there is.
    public static func nextEvent(in rows: [LockScreenRow]) -> LockScreenRow? {
        rows.first { !$0.id.hasPrefix("holiday:") } ?? rows.first
    }
}
