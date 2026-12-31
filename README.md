# DesktopPager（デスクトップページャー）

デスクトップのアイコンを、名前の付いた「ページ」に分けて切り替えるアプリです。Mac と Windows に対応する予定です。

**現在は開発中です。まだ公開していないため、ダウンロードはできません。**

- 使い方：[ドキュメント（下書き）](docs/ドキュメント.md)
- 紹介ページ：https://mariok0413-lang.github.io/tray-launcher/desktop-pager.html

## 主な機能

- デスクトップのアイコンを複数のページに分けて表示
- メニューバー（Mac）、タスクトレイ（Windows）、デスクトップ上の切り替えバーからページを切り替え
- アイコンのドラッグ＆ドロップで、別のページへ移動
- ページの名前と色の変更、並べ替え、削除
- ページ分けのオン／オフ

## ファイルの扱い

ページを切り替えたり、アイコンを別のページに移したりしても、ファイルの保存場所は変わりません。DesktopPager が保存するのは「どのアイコンを、どのページの、どの位置に表示するか」という情報です。

使用中は OS 標準のデスクトップアイコンを非表示にし、DesktopPager がアイコンを表示します。終了すると、標準の表示に戻ります。

## 構成

| フォルダ | 内容 |
|---|---|
| `macos/` | Mac 版（Swift、macOS 15.4 以降） |
| `windows/` | Windows 版（C#、.NET 8、Avalonia） |
| `docs/` | ドキュメント |

---

DesktopPager (in development, not yet available for download) — split your desktop icons into named pages and switch between them on Mac and Windows. Your files stay where they are.
