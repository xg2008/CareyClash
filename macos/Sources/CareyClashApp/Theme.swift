import SwiftUI
import AppKit
import CareyClashShared

struct CCTheme {
    let dark: Bool

    var bg: Color { dark ? Color(red: 24/255, green: 24/255, blue: 28/255) : Color(red: 242/255, green: 244/255, blue: 248/255) }
    var card: Color { dark ? Color(red: 36/255, green: 36/255, blue: 42/255) : Color.white }
    var textPrimary: Color { dark ? Color(red: 243/255, green: 244/255, blue: 246/255) : Color(red: 23/255, green: 27/255, blue: 38/255) }
    var textSub: Color { dark ? Color(red: 156/255, green: 163/255, blue: 175/255) : Color(red: 126/255, green: 136/255, blue: 154/255) }
    var divider: Color { dark ? Color(red: 55/255, green: 55/255, blue: 64/255) : Color(red: 238/255, green: 240/255, blue: 245/255) }
    var segTrack: Color { dark ? Color(red: 46/255, green: 46/255, blue: 54/255) : Color(red: 226/255, green: 232/255, blue: 240/255) }

    static let iosBlue = Color(red: 0/255, green: 122/255, blue: 255/255)
    static let emerald = Color(red: 16/255, green: 185/255, blue: 129/255)
    static let teal = Color(red: 15/255, green: 118/255, blue: 110/255)
    static let amber = Color(red: 245/255, green: 158/255, blue: 11/255)
    static let rose = Color(red: 244/255, green: 63/255, blue: 94/255)
    static let indigo = Color(red: 99/255, green: 102/255, blue: 241/255)
    static let iosGreen = Color(red: 52/255, green: 199/255, blue: 89/255)

    var aiAccent: Color { dark ? Color(red: 165/255, green: 180/255, blue: 252/255) : Color(red: 79/255, green: 70/255, blue: 229/255) }
    var dlAccent: Color { dark ? Color(red: 52/255, green: 211/255, blue: 153/255) : Self.teal }
}

struct IOSToggle: View {
    @Binding var isOn: Bool
    var onChange: ((Bool) -> Void)? = nil

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.78)) {
                isOn.toggle()
            }
            onChange?(isOn)
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? CCTheme.iosGreen : Color(red: 203/255, green: 213/255, blue: 225/255).opacity(0.65))
                    .frame(width: 42, height: 24)
                Circle()
                    .fill(Color.white)
                    .frame(width: 20, height: 20)
                    .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                    .padding(2)
            }
        }
        .buttonStyle(.plain)
    }
}

struct SettingSquircleIcon: View {
    let text: String
    let color: Color

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(color)
                .frame(width: 26, height: 26)
            Text(text)
                .font(.system(size: 12.5))
                .foregroundColor(.white)
        }
    }
}

struct GroupSectionHeader: View {
    let title: String
    let theme: CCTheme

    var body: some View {
        Text(title)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundColor(theme.textSub)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 6)
            .padding(.top, 10)
            .padding(.bottom, 5)
    }
}

struct BrandFaviconBadge: View {
    let domain: String
    let accent: Color
    @State private var image: NSImage? = nil

    var body: some View {
        ZStack {
            if let img = image {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 20, height: 20)
                    .cornerRadius(4)
            } else {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(accent)
                    .frame(width: 24, height: 24)
                Text(String(domain.prefix(1)).uppercased())
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(.white)
            }
        }
        .frame(width: 24, height: 24)
        .onAppear { loadFavicon() }
    }

    private func loadFavicon() {
        let safe = domain.replacingOccurrences(of: ":", with: "_").replacingOccurrences(of: "/", with: "_") + ".png"
        let localPath = (AppPaths.faviconsDir as NSString).appendingPathComponent(safe)
        if let img = NSImage(contentsOfFile: localPath) {
            self.image = img
            return
        }
        guard let enc = domain.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://www.google.com/s2/favicons?sz=32&domain=\(enc)") else { return }
        URLSession.shared.dataTask(with: url) { data, _, _ in
            if let d = data, d.count > 60, let img = NSImage(data: d) {
                try? d.write(to: URL(fileURLWithPath: localPath), options: .atomic)
                DispatchQueue.main.async { self.image = img }
            }
        }.resume()
    }
}
