#if DEBUG
import SwiftUI

// iOS draws notifications itself, and the Simulator can't be locked, so
// these mockups compose the lock screen and a banner from the payload the
// daemon sends (rho docs/push.md): the clear alert is the machine and
// "Needs you"; the service extension opens the sealed part and shows the
// session's title and question in its place.

/// What one notification shows.
struct NotificationContent {
    var machine = "workstation"
    var title = "Fix the flaky reconnect test"
    var question = "Run `cargo test -p rho-ui-core reconnect`?"
    /// False before the service extension opens it, or when it can't.
    var opened = true
    var actions = ["Allow once", "Allow for this session", "Deny"]
}

/// The lock screen with a notification on it, or long-pressed open to its
/// actions, which ask for Face ID before they answer.
struct LockScreenMockup: View {
    var content = NotificationContent()
    var expanded = false

    var body: some View {
        ZStack(alignment: .top) {
            Wallpaper()
            VStack(spacing: Space.joined.points) {
                Text(Fixtures.now, format: .dateTime.weekday(.wide).month(.wide).day())
                    .font(.title3.weight(.semibold))
                    .padding(.top, SystemMockupLayout.lockDateTop.points)
                Text("9:41")
                    .font(.system(size: SystemMockupLayout.lockClock.points, weight: .bold, design: .rounded))
                Spacer()
                if expanded {
                    VStack(spacing: SystemMockupLayout.notificationActionGap.points) {
                        NotificationCard(content: content, expanded: true)
                        ActionsMenu(actions: content.actions)
                    }
                    .padding(.horizontal, SystemMockupLayout.screenInset.points)
                    .padding(.bottom, SystemMockupLayout.expandedBottom.points)
                } else {
                    NotificationCard(content: content)
                        .padding(.horizontal, SystemMockupLayout.screenInset.points)
                        .padding(.bottom, SystemMockupLayout.collapsedBottom.points)
                }
            }
            .foregroundStyle(.white)
        }
    }
}

/// A banner over another app, as it slides in while the phone is in use.
struct BannerMockup: View {
    var content = NotificationContent()

    var body: some View {
        ZStack(alignment: .top) {
            Wallpaper()
            HomeIcons()
                .padding(.top, SystemMockupLayout.homeTop.points)
            NotificationCard(content: content)
                .padding(.horizontal, SystemMockupLayout.screenInset.points)
                .padding(.top, SystemMockupLayout.bannerTop.points)
        }
    }
}

private struct NotificationCard: View {
    let content: NotificationContent
    var expanded = false

    var body: some View {
        HStack(alignment: .top, spacing: SystemMockupLayout.notificationIconGap.points) {
            AppIconMockup(side: SystemMockupLayout.notificationIcon.points)
            VStack(alignment: .leading, spacing: SystemMockupLayout.notificationLineGap.points) {
                HStack(alignment: .firstTextBaseline) {
                    Text(content.opened ? content.title : content.machine)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    Text("now")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if content.opened {
                    Text(content.machine)
                        .font(.subheadline)
                }
                Text(content.opened ? content.question.replacingOccurrences(of: "`", with: "") : "Needs you")
                    .font(.subheadline)
                    .lineLimit(expanded ? 6 : 2)
            }
        }
        .padding(SystemMockupLayout.cardInset.points)
        .glassEffect(.regular, in: .rect(cornerRadius: SystemMockupLayout.cardRadius.points))
        .environment(\.colorScheme, .light)
    }
}

/// The actions a long press shows. Each is `.authenticationRequired`, so
/// iOS asks for Face ID before the app answers.
private struct ActionsMenu: View {
    let actions: [String]

    var body: some View {
        VStack(spacing: Space.joined.points) {
            ForEach(Array(actions.enumerated()), id: \.offset) { index, action in
                if index > 0 { Divider() }
                HStack {
                    Text(action)
                        .foregroundStyle(action == "Deny" ? Color.red : Color.primary)
                    Spacer()
                    Image(systemName: action == "Deny" ? "xmark" : "checkmark")
                        .foregroundStyle(action == "Deny" ? Color.red : Color.primary)
                }
                .padding(.horizontal, SystemMockupLayout.actionInset.points)
                .frame(minHeight: SystemMockupLayout.actionHeight.points)
            }
        }
        .glassEffect(.regular, in: .rect(cornerRadius: SystemMockupLayout.cardRadius.points))
        .frame(width: SystemMockupLayout.actionMenuWidth.points)
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.colorScheme, .light)
    }
}

/// The app's icon (`AppIcon.icon`), as iOS draws it on its home screen and
/// its notifications: the flat, light copy the build writes beside the app
/// for iOS's older icon slots, as Icon Composer's layers don't load as an
/// image.
struct AppIconMockup: View {
    let side: CGFloat

    /// Its name is the one Info.plist lists: an iPhone app has one,
    /// `AppIcon60x60`. Read once, so a missing one fails with a message.
    private static let icon: UIImage = {
        let icons = Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        guard let name = (primary?["CFBundleIconFiles"] as? [String])?.first,
              let icon = UIImage(named: name)
        else { preconditionFailure("the build wrote no flat app icon (CFBundleIconFiles)") }
        return icon
    }()

    var body: some View {
        Image(uiImage: Self.icon)
            .resizable()
            .frame(width: side, height: side)
            .clipShape(.rect(cornerRadius: side * SystemMockupLayout.appIconCornerRatio))
    }
}

private struct Wallpaper: View {
    var body: some View {
        LinearGradient(
            colors: [Color(red: 0.16, green: 0.22, blue: 0.45), Color(red: 0.42, green: 0.3, blue: 0.55), Color(red: 0.85, green: 0.55, blue: 0.45)],
            startPoint: .top, endPoint: .bottom
        )
        .ignoresSafeArea()
    }
}

/// A home screen's worth of plain tiles behind the banner.
private struct HomeIcons: View {
    var body: some View {
        LazyVGrid(
            columns: Array(
                repeating: GridItem(.flexible(), spacing: SystemMockupLayout.homeColumnGap.points),
                count: SystemMockupLayout.homeIconColumns
            ),
            spacing: SystemMockupLayout.homeRowGap.points
        ) {
            ForEach(0 ..< SystemMockupLayout.homeIconCount, id: \.self) { index in
                RoundedRectangle(cornerRadius: SystemMockupLayout.homeIconRadius.points)
                    .fill(.white.opacity(index == 5 ? 0 : 0.28))
                    .frame(width: SystemMockupLayout.homeIcon.points, height: SystemMockupLayout.homeIcon.points)
                    .overlay { if index == 5 { AppIconMockup(side: SystemMockupLayout.homeIcon.points) } }
            }
        }
        .padding(.horizontal, SystemMockupLayout.homeGridInset.points)
    }
}

#Preview("Lock screen") { LockScreenMockup() }
#Preview("Lock screen, actions") { LockScreenMockup(expanded: true) }
#Preview("Banner") { BannerMockup() }
#endif
