import SwiftUI

/// 底部导航与原版一致：首页 / 代理 / 配置 / 工具。
struct ContentView: View {
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            HomeView(selectedTab: $selectedTab)
                .tabItem { Label("首页", systemImage: "house") }
                .tag(0)
            ProxiesView()
                .tabItem { Label("代理", systemImage: "network") }
                .tag(1)
            ProfilesView()
                .tabItem { Label("配置", systemImage: "doc.on.doc") }
                .tag(2)
            ToolsView()
                .tabItem { Label("工具", systemImage: "wrench.and.screwdriver") }
                .tag(3)
        }
    }
}

/// 页面骨架：Material 大标题 + 滚动内容，surface 底。
/// trailing 放页面级动作（如导入、测速），与原版 AppBar 动作位对应。
struct PageScaffold<Trailing: View, Content: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    init(
        title: String,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .center) {
                        Text(title)
                            .font(.largeTitle.bold())
                        Spacer()
                        trailing
                    }
                    content
                }
                .padding(16)
            }
            .background(Theme.background)
            .navigationBarHidden(true)
        }
    }
}

extension PageScaffold where Trailing == EmptyView {
    init(title: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, trailing: { EmptyView() }, content: content)
    }
}
