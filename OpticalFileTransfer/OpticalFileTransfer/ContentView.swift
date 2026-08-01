import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            SendView()
                .tabItem {
                    Label("发送", systemImage: "qrcode")
                }
            ReceiveView()
                .tabItem {
                    Label("接收", systemImage: "camera.viewfinder")
                }
        }
#if os(macOS)
        .frame(minWidth: 720, minHeight: 640)
#endif
    }
}

#Preview {
    ContentView()
}
