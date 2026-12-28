import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("首页", systemImage: "house") }
            ProfilesView()
                .tabItem { Label("配置", systemImage: "doc.text") }
            ProxiesView()
                .tabItem { Label("代理", systemImage: "arrow.triangle.branch") }
            LogsView()
                .tabItem { Label("日志", systemImage: "list.bullet.rectangle") }
        }
        .background(Theme.background)
    }
}

/// 页面骨架：衬线大标题 + 橙线 + 内容，底色奶油纸/暖黑。
struct PageScaffold<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(title)
                            .font(.system(.largeTitle, design: .serif).bold())
                        AccentLine()
                    }
                    content
                }
                .padding(24)
            }
            .background(Theme.background)
            .navigationBarHidden(true)
        }
    }
}
