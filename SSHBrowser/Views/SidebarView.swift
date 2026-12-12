import SwiftUI

/// 从左侧滑出的侧边栏：账号、代理状态和主要入口都在这里，网页相关操作留在 `…` 菜单。
struct SidebarView: View {
    @EnvironmentObject private var model: BrowserModel
    @EnvironmentObject private var routes: RouteCenter
    @ObservedObject private var googleAccount: GoogleAccountStore

    var onClose: () -> Void

    init(googleAccount: GoogleAccountStore, onClose: @escaping () -> Void) {
        self.googleAccount = googleAccount
        self.onClose = onClose
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            accountHeader
            proxyCard

            ScrollView(showsIndicators: false) {
                VStack(spacing: 6) {
                    sidebarButton("sparkles", "智能体") {
                        open { model.showAgentHome = true }
                    }
                    sidebarButton("bookmark", "书签") {
                        open { model.showBookmarks = true }
                    }
                    sidebarButton("clock.arrow.circlepath", "历史记录") {
                        open { model.showHistory = true }
                    }
                    sidebarButton("arrow.down.circle", "下载内容") {
                        open { model.showDownloads = true }
                    }
                    Divider()
                        .padding(.vertical, 6)
                    sidebarButton("gearshape", "设置") {
                        open { model.showSettings = true }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 4)
            }

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.caption2)
                Text("只代理澜览自己的网页，不是系统 VPN")
                    .font(.caption2)
            }
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .frame(width: 300)
        .frame(maxHeight: .infinity, alignment: .top)
        .background {
            Rectangle()
                .fill(.regularMaterial)
                .ignoresSafeArea()
        }
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(width: 0.5)
                .ignoresSafeArea()
        }
    }

    private var accountHeader: some View {
        HStack(spacing: 12) {
            Button {
                open { model.showGoogleAccount = true }
            } label: {
                GoogleAvatarView(account: googleAccount, size: 44)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(googleAccount.isSignedIn ? (googleAccount.statusTitle) : "澜览")
                    .font(.headline)
                    .lineLimit(1)
                Text(googleAccount.isSignedIn ? "已登录谷歌账号" : "点这里登录谷歌账号")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("收起侧边栏")
        }
        .padding(.horizontal, 16)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    private var proxyCard: some View {
        Button {
            open { model.showSettings = true }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(proxyTint)
                        .frame(width: 7, height: 7)
                    Text(routes.mode.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                Text(routes.status)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    private var proxyTint: Color {
        if routes.proxyReady { return .green }
        if routes.isConnecting { return .orange }
        return .red
    }

    private func sidebarButton(_ icon: String, _ title: String, detail: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 24)
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                Spacer(minLength: 4)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 先收起侧边栏，再弹对应的 sheet，避免两个转场叠在一起。
    private func open(_ action: @escaping () -> Void) {
        onClose()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            action()
        }
    }
}
