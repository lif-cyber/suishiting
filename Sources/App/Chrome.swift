import SwiftUI
import UIKit

/// 底部迷你播放条（M1 接入播放引擎，当前为静态占位）
struct MiniBar: View {
    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Theme.fill)
                .frame(width: 42, height: 42)
                .overlay(
                    Text("♪")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Theme.label3)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text("未播放")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.label)
                Text("选择一首歌开始")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.label2)
            }

            Spacer(minLength: 0)

            Image(systemName: "play.fill")
                .font(.system(size: 19))
                .foregroundStyle(Theme.label)
                .frame(width: 40, height: 40)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Theme.sep)
                .frame(height: 0.5)
        }
    }
}

/// 底部 Tab 栏
struct TabBar: View {
    @Binding var selection: AppTab

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases) { item in
                Button {
                    guard selection != item else { return }
                    withAnimation(.easeOut(duration: 0.2)) { selection = item }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.icon)
                            .font(.system(size: 21, weight: .regular))
                        Text(item.title)
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(selection == item ? Theme.tint : Theme.label2)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 6)
        .padding(.bottom, 2)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Theme.sep)
                .frame(height: 0.5)
        }
    }
}
