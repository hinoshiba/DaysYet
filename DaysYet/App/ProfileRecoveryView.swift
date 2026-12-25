import SwiftUI

struct ProfileRecoveryView: View {
    @ObservedObject var store: ProfileStore
    @State private var retryFailed = false
    @State private var confirmReset = false

    var body: some View {
        ContentUnavailableView {
            Label(L10n.text("保存データを読み込めません", "Can’t read saved data"),
                  systemImage: "exclamationmark.triangle")
        } description: {
            Text(retryFailed ? L10n.text(
                "再読み込みに失敗しました。保存データは変更していません。",
                "DaysYet still can’t read your data. It remains unchanged."
            ) : L10n.text(
                "保存データを上書きしないように、編集を一時停止しています。",
                "Editing is paused to protect your saved data."
            ))
        } actions: {
            VStack(spacing: 16) {
                Button(L10n.text("再読み込み", "Try Again")) {
                    store.retryReadingProfile()
                    retryFailed = store.needsRecovery
                }
                .buttonStyle(.borderedProminent)
                Button(L10n.text("保存データを消去…", "Delete Saved Data…"), role: .destructive) {
                    confirmReset = true
                }
            }
        }
        .alert(L10n.text("保存データを消去しますか？", "Delete saved data?"), isPresented: $confirmReset) {
            Button(L10n.text("キャンセル", "Cancel"), role: .cancel) {}
            Button(L10n.text("消去", "Delete"), role: .destructive) {
                store.discardUnreadableProfile()
            }
        } message: {
            Text(L10n.text(
                "この端末に保存した日付、目標、表示設定を消去します。この操作は取り消せません。",
                "This deletes saved dates, goals and display settings on this device. This cannot be undone."
            ))
        }
    }
}
