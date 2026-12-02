import Network
import Observation
import SwiftUI

/// Live reachability for the hosted API. Used to keep the last-synced
/// cookbook/cupboard on screen when the phone is offline, and to kick a
/// refresh the moment connectivity comes back.
@Observable
@MainActor
final class Connectivity {
    /// True until the first path update arrives, so a banner doesn't flash
    /// on launch before NWPathMonitor has spoken.
    private(set) var isOnline = true
    private(set) var hasPath = false

    var isOffline: Bool { hasPath && !isOnline }

    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private let queue = DispatchQueue(label: "anything-i-want.connectivity")

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self else { return }
                self.isOnline = path.status == .satisfied
                self.hasPath = true
            }
        }
        monitor.start(queue: queue)
    }
}

/// Compact strip shown while the last-synced cache is standing in for the
/// server. Sage, not error-red — this is expected, not a crash.
struct OfflineBanner: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 12, weight: .semibold))
            Text("Offline — showing recipes saved on this phone")
                .font(Theme.body(12.5, weight: .semibold))
        }
        .foregroundStyle(Theme.sage800)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .padding(.horizontal, Theme.screenPadding)
        .background(Theme.sage100)
    }
}

/// Shown only after an automatic refresh (launch/foreground/reconnect) has
/// already failed twice in a row over an existing cache — see
/// RecipeStore/PantryStore.loadRemote. Terracotta, not sage: unlike being
/// offline, this is a real failure worth a manual nudge, not a normal state.
struct RefreshFailedBanner: View {
    let message: String
    var onRetry: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
                .font(.system(size: 12, weight: .semibold))
            Text(message)
                .font(Theme.body(12.5, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 8)
            Button("Retry", action: onRetry)
                .font(Theme.body(12.5, weight: .bold))
                .buttonStyle(.plain)
        }
        .foregroundStyle(Theme.accent700)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .padding(.horizontal, Theme.screenPadding)
        .background(Theme.accent100)
    }
}

/// When this copy of the app was signed, and when that signature stops
/// launching it. A free Apple developer install lasts 7×24 hours from
/// `CreationDate`, not seven midnights; reading the embedded profile is the
/// real deadline, and it resets on every reinstall. Year-long and App Store
/// builds have no short profile, so `current` is nil and the banner stays hidden.
struct AppInstall: Equatable {
    var installedAt: Date
    var expiresAt: Date

    /// Seconds until the profile stops launching the app. Negative once it has lapsed.
    func remaining(at now: Date) -> TimeInterval {
        expiresAt.timeIntervalSince(now)
    }

    func bannerText(at now: Date) -> String {
        let seconds = remaining(at: now)
        if seconds <= 24 * 60 * 60 {
            return expiringBanner(seconds: seconds)
        }
        let date = shortDateString(installedAt)
        let days = max(1, Int((seconds / (24 * 60 * 60)).rounded()))
        if days <= 1 {
            return L("Installed \(date) · 1 day left")
        }
        return L("Installed \(date) · \(days) days left")
    }

    /// The last 24 hours are the only window where a reinstall warning can
    /// still be read. Minutes tick down with the clock. After the profile
    /// lapses the app will not open.
    private func expiringBanner(seconds: TimeInterval) -> String {
        let totalMinutes = max(1, Int(ceil(max(seconds, 0) / 60)))
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        switch (hours, minutes) {
        case (0, 1):
            return L("Expiring in 1 min - Reinstall!")
        case (0, _):
            return L("Expiring in \(minutes) min - Reinstall!")
        case (1, 0):
            return L("Expiring in 1 hour - Reinstall!")
        case (1, _):
            return L("Expiring in 1 hour \(minutes) min - Reinstall!")
        case (_, 0):
            return L("Expiring in \(hours) hours - Reinstall!")
        default:
            return L("Expiring in \(hours) hours \(minutes) min - Reinstall!")
        }
    }

    /// Read once per launch: RootView asks on every redraw, and the
    /// profile can't change while the app is running.
    static let current: AppInstall? = {
        guard let profile = provisioningDates() else { return nil }
        let lifetime = profile.expires.timeIntervalSince(profile.created)
        guard lifetime > 0, lifetime <= 14 * 24 * 60 * 60 else { return nil }
        return AppInstall(installedAt: profile.created, expiresAt: profile.expires)
    }()

    private static func provisioningDates() -> (created: Date, expires: Date)? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8))
        else { return nil }
        let plistData = data[start.lowerBound..<end.upperBound]
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              let created = plist["CreationDate"] as? Date,
              let expires = plist["ExpirationDate"] as? Date
        else { return nil }
        return (created, expires)
    }
}

struct InstallBanner: View {
    let install: AppInstall

    var body: some View {
        // `.everyMinute` re-reads the deadline while the app is open, including
        // after it has been sitting in the background for a few days.
        TimelineView(.everyMinute) { context in
            let seconds = install.remaining(at: context.date)
            if seconds > 0 {
                let urgent = seconds < 2 * 24 * 60 * 60
                HStack(spacing: 8) {
                    Image(systemName: "clock")
                        .font(.system(size: 12, weight: .semibold))
                    Text(install.bannerText(at: context.date))
                        .font(Theme.body(12.5, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .foregroundStyle(urgent ? Theme.accent800 : Theme.neutral700)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .padding(.horizontal, Theme.screenPadding)
                .background(urgent ? Theme.accent100 : Theme.neutral100)
            }
        }
    }
}
