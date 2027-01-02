import SwiftUI

/// Where a box comes from, for someone who has none saved yet: the mark, what the app is, and three steps.
struct WelcomeView: View {
    /// Big: on an iPad's empty detail column, or in its own sheet. Small: at the top of the list on a phone.
    var large = false
    @Environment(\.openURL) private var openURL
    static let install = URL(string: "https://skyctl.app/install/")!

    var body: some View {
        VStack(alignment: .leading, spacing: large ? 24 : 18) {
            if large {
                VStack(spacing: 10) {
                    Image("Mark").resizable().scaledToFit().frame(width: 96, height: 96).accessibilityHidden(true)
                    Text("SkyCtl").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Text("The remote control for the SkyCtl computer at your telescope.").font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity)
            } else {
                // the list's own title already says SkyCtl
                HStack(spacing: 14) {
                    Image("Mark").resizable().scaledToFit().frame(width: 56, height: 56).accessibilityHidden(true)
                    Text("The remote control for the SkyCtl computer at your telescope.").font(.headline).fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 16) {
                Step(number: 1, title: "You need a SkyCtl box", text: "A Raspberry Pi or a computer by your telescope, running SkyCtl.") {
                    Link(destination: Self.install) { Text("skyctl.app/install").font(.subheadline.weight(.semibold)).foregroundStyle(Color.skyAccent) }
                }
                Step(number: 2, title: "Join its network", text: "Connect this device to the same Wi-Fi as the box, or to the box's own hotspot.") { EmptyView() }
                Step(number: 3, title: "Open it here", text: "The box appears in the list by itself. Or add it with + by its address or QR code.") { EmptyView() }
            }

            Button { openURL(Self.install) } label: {
                Text("No box yet? How to set one up").font(.headline).foregroundStyle(.black).multilineTextAlignment(.center).frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).controlSize(.large)
        }
        .frame(maxWidth: large ? 520 : .infinity)
    }

    private struct Step<Extra: View>: View {
        let number: Int
        let title: LocalizedStringKey
        let text: LocalizedStringKey
        @ViewBuilder let extra: () -> Extra
        @ScaledMetric(relativeTo: .headline) private var size = 30.0

        var body: some View {
            HStack(alignment: .top, spacing: 14) {
                Text(number, format: .number).font(.headline).foregroundStyle(.black)
                    .frame(width: size, height: size).background(Circle().fill(Color.skyAccent)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(text).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    extra()
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text("Step \(number): \(Text(title)). \(Text(text))"))
        }
    }
}

/// The steps again, from the list's "?" once a box is saved.
struct WelcomeSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView { WelcomeView(large: true).padding(24).frame(maxWidth: .infinity) }
                .navigationTitle("Getting started").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { dismiss() } }
        }
    }
}

/// Asked once, at first launch: never on by default (ADR 0012).
struct NewsQuestion: View {
    @EnvironmentObject private var news: NewsStore
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "newspaper").foregroundStyle(Color.skyAccent).accessibilityHidden(true)
                Text("Show SkyCtl news here?").font(.headline).accessibilityAddTraits(.isHeader)
            }
            Text("The app will fetch a small news file from skyctl.app. Nothing about you or your boxes is sent.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("You can change this later in the menu.").font(.footnote).foregroundStyle(.secondary)
            ViewThatFits {
                HStack { yes; no }
                VStack(alignment: .leading) { yes; no }
            }
        }.padding(.top, 14).padding(.bottom, 10)
    }
    private var yes: some View { Button { news.set(true) } label: { Text("Yes, show news").foregroundStyle(.black) }.buttonStyle(.borderedProminent) }
    private var no: some View { Button("No thanks") { news.set(false) }.buttonStyle(.bordered) }
}

/// One news item: plain text only, the link opens in the browser on a tap (ADR 0007).
struct NewsRow: View {
    let item: NewsItem
    @Environment(\.openURL) private var openURL
    var body: some View {
        Button { openURL(item.url) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: item.title).font(.headline).foregroundStyle(.primary)
                if !item.summary.isEmpty { Text(verbatim: item.summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(4) }
                HStack(spacing: 4) {
                    Text(verbatim: item.shownDate)
                    Text(verbatim: "·").accessibilityHidden(true)
                    Text(verbatim: item.url.host() ?? "")
                    Image(systemName: "arrow.up.right").accessibilityHidden(true)
                }.font(.caption).foregroundStyle(.tertiary)
            }.padding(.vertical, 2)
        }
        .accessibilityHint(Text("Opens in the browser"))
    }
}
