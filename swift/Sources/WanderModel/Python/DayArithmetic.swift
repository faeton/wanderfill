/// `datetime.date` arithmetic for the modules that count days: a day's ordinal, the day
/// so many days on, and the days between two.
extension Day {
    /// `date.toordinal()`: 1 for 1 January of year 1.
    public var ordinal: Int { Day.ordinal(year, month, day) }

    /// `date.fromordinal(n)`
    public init(ordinal: Int) {
        let (y, m, d) = Day.fromOrdinal(ordinal)
        self.init(y, m, d)
    }

    /// `date + timedelta(days=n)`
    public func adding(days: Int) -> Day { Day(ordinal: ordinal + days) }

    /// `(self - other).days`
    public func days(since other: Day) -> Int { ordinal - other.ordinal }

    /// The day so many days after 1970-01-01; before it for a negative number.
    public init(daysSince1970 days: Int) { self.init(ordinal: days + 719_163) }

    public var daysSince1970: Int { ordinal - 719_163 }
}
