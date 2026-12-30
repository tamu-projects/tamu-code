# Security

[日本語](#日本語)

## Reporting a problem

Please do not open a public issue. Use the **Security** tab of this repository and choose **Report a vulnerability**: the report is not public. Say what somebody could do with the problem, how to bring it about (a small folder or file is best), and which commit of Tamu Code and which version of macOS you used.

There is one maintainer and no promise of how soon an answer comes. Only the latest commit on `main` is looked after.

## What counts

Tamu Code opens folders and files that can come from anywhere. Whatever breaks one of these is a security problem:

- Opening a folder or a file runs nothing that came with it. In a repository that could have Git run commands, Git is only asked where it is and which settings it has until you allow more, and previews run no scripts until you allow them. (Both can be changed in the settings.)
- A preview reads only what is in the opened folder, and with the network closed nothing of it leaves the Mac, apart from the limit that the [README](README.md#what-a-preview-may-do) names.
- Saving, renaming and moving write only where you asked, and replace nothing without a question.

What the app is kept from doing, and what was left out on purpose, is in [docs/hardening-scope.md](docs/hardening-scope.md) (in Japanese).

## 日本語

セキュリティの問題は、公開の Issue に書かず、このリポジトリの **Security** タブの **Report a vulnerability** から報告してください。内容は公開されません。その問題で何ができるか、再現の手順（小さなフォルダかファイルがあると助かります）、Tamu Code のコミットと macOS のバージョンを書いてください。

管理者は 1 人で、返事までの日数は約束できません。対象は `main` の最新のコミットだけです。
