/// What every request of this package says it is.
public enum Wanderfill {
    /// Identify ourselves honestly. An operator who can see which traffic is this tool can
    /// rate-limit or block it specifically, which is a better outcome for everyone than
    /// being indistinguishable from a browser and getting a whole traffic shape banned.
    public static let userAgent = "wanderfill-swift/0.1 (+https://github.com/faeton/wanderfill)"
}
