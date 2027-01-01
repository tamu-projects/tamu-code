# 堅牢化の範囲：持ち込む規則と見送る規則

前の実装は、レビューのたびに保存と Quick Open の規則が増え、ソース約 1,400 行とテスト約 3,000 行になった。作り直しでは範囲を先に決める。この文書は、前の実装の設計メモ（保存、Quick Open、検索、Git と監視）に書かれていた規則を仕分けた結果と、作り直しの中で計測や試作、利用者の要望から決めた規則（ビューアとプレビュー、リポジトリを書き換える git の呼び出し、ファイルツリーからの操作、設定ファイル、利用者のアイコン）の一覧で、保存・文書・エディタの入力・Quick Open・検索・Git・監視・ビューアを触る前に読む。

## 判定基準

持ち込むのは、次のどちらかに当たる規則だけ。

- 保存するか閉じるかしたときに、利用者が気づかないまま内容が失われる。
- 開いている文書とは別のファイルが壊れる、または意図しないファイルが開く。

それ以外（表示の乱れ、権限の細部、まれな順序での使い勝手）は、ここに記録して見送る。見送った規則を後から入れるときは、実際に起きた例を先にテストにする。

ブランチの切り替え中の保存と、保存を頼んだ本文のファイルが消える・替わる場合の順序は、2026-12-30 で締め切った（利用者の決定）。7 回のレビューのうち 6 回で、この箇所の別の順序が見つかり、そのたびに足した状態や印に、次の指摘が付いた。以後、いくつもの出来事が決まった順に重なったときだけ起きる指摘は、内容が失われるものでも、実装に入れず、ここに記録する。実際に使っていて起きたものは直す。直すときは、状態を足すより、例外を消すことを先に考える。

## 保存と文書

### 持ち込む

読み込み

- デコードを先に行い、成功したときだけ文書の状態を確定する（途中で失敗して、本文と文字コードが食い違った状態を残さない）。
- 編集中の文書を、テキストとして読めない内容で置き換えない。再読み込みは失敗を返し、編集は残る。
- ファイルが消えている文書を、文字コードを選んで開き直しても、本文を残す。読むものが無いのに、本文を空にしていた（`reopeningAFileThatIsGoneKeepsTheText`。2026-12-29）。

書き込み

- 書き込みの経路は 1 つだけ。本文全体を一時ファイルに書き、照合し、置き換える。「照合してから本文を書く」経路は持たない（書いている間に入った外部変更を上書きする）。
- 一時ファイルは置き換える実体の隣に、元の名前と無関係な短い名前で作る（元の名前から作ると、長い名前で作れなかった）。
- 書き込み、`fsync`、`close` の結果を、置き換える前に見る。どれかが失敗したら、元のファイルは無傷で、一時ファイルも残さない（容量不足などの遅れて届くエラーで、欠けたファイルに置き換えない）。`fsync` に対応していないファイルシステムはそのまま進める。
- メモリ上の本文は常に LF。保存の直前にもう一度正規化する（CR が紛れ込んでいても `CR CR LF` を書かない）。
- 本文も形式も変わっておらず、ディスクにファイルがある文書は書き直さない（改行が混在したファイルを、何もしていない保存で書き換えない）。
- 保存先が消えていたら作り直す（Save As がないので、失敗させると本文の行き場がなくなる）。権限は、最後にディスクで見たものを使う。
- 置き換えるのは通常のファイルだけ（2026-12-13、レビューの指摘）。文書の名前の場所にフォルダが在るとき（ファイルを外で動かして同じ名前のフォルダを作った、ブランチを切り替えた）、置き換えるとフォルダが中身ごと消える。保存を始めるときと、置き換える直前の 2 回見て、通常のファイルでなければ失敗させる。競合にはしない（競合は「上書きしますか」に進み、同意しても同じ結果で、確認が回り続ける）。利用者が上書きに同意していても同じ（`aFolderInThePlaceOfTheFileIsNeverReplaced`、`aFolderThatTakesTheFilesPlaceWhileSavingIsNotReplaced`、`aFolderUnderTheDocumentsNameIsNotReplacedWhateverIsAnswered`、`aFolderThatTookTheFilesPlaceIsNotReplacedByClosingWithASave`）。
- 保存を始めたときに無かった保存先に、後からファイルが出来ていたら、置き換えずに競合にする。拒むのはファイルシステム自身（`RENAME_EXCL`）で、先に存在を調べるだけにしない（`aFileMadeWhileSavingToAMissingPathIsNotReplaced`）。保存の途中で消えた保存先は、元の権限で作り直す（`aFileThatWentAwayWhileSavingIsMadeAgainWithItsPermissions`）。作ってよい保存に限る（下の「シンボリックリンク」の `FileReplacer.Creation`）。

競合の検出

- ディスクの内容が基準の版（読み込み・保存・「自分の編集を残す」を選んだ時点の版）と違えば、保存を競合として止める。上書きするかは利用者が決める。
- 比べるのは内容（SHA-256）。更新日時とサイズが同じまま内容が変わることがある。逆に、日時だけの変更（`touch`、同じ内容の書き直し）は競合にしない。
- 一致とみなすのは、両方の内容を読めて等しいときだけ。どちらも読めないときは競合にする（一致とみなすと、読めないファイルを確認なしで上書きする）。
- 照合は、一時ファイルを書き終えた後、置き換えの直前に行う。照合している間に書き換えられた場合も競合にする（前後の `stat` を比べる）。
- 上書きの同意は、聞いた時点の版に結び付ける（2026-12-13、レビューの指摘）。競合を返すときにディスクの版（`stat` と SHA-256）を控え、同意の後の保存は、ディスクがその版か基準の版のときだけ置き換える。確認を出している間にもう一度書き換えられたら、再び競合にして聞き直す。それまでは、同意があれば照合をすべて省いていた（`overwritingIsForTheVersionThatWasAskedAbout`、`overwritingComparesTheContentOfWhatWasAskedAbout`、`aChangeMadeWhileTheQuestionIsUpIsAskedAboutAgain`）。確認の間にファイルが消えたか、基準の版に戻ったときは、聞き直さずに書く（`aFileThatWentAwayOrCameBackWhileTheQuestionWasUpIsWritten`）。消えたときの例外は 2 つで、頼まれたときと別の場所になる保存（下の「シンボリックリンク」）と、ブランチの切り替えを待った保存（「リポジトリを書き換える呼び出し」）は作らない。聞いた時点で読めなかったファイルは内容を比べられないので、`stat` が同じなら置き換えに進む（進まないと、確認が終わらない。`aFileThatCannotBeReadDoesNotKeepAskingToBeOverwritten`）。
  - 「UTF-8 で保存しますか」への同意も、その保存だけのもの。文書の文字コードは、書けたときに変える（`DocumentFile.save` の `in`。2026-12-26、レビューの指摘）。同意した時点で変えていたときは、その後の確認で保存をやめても文字コードが UTF-8 のまま残り、編集を取り消しても未保存で、次の「すべて保存」が元のファイルを UTF-8 に変えた（`aSaveThatIsNotMadeLeavesTheEncodingAlone`）。
  - 聞いた版は、確認を出した側が持ち、同意と一緒に渡す（`DocumentFile.FoundVersion`。2026-12-26、レビューの指摘）。文書に 1 つだけ控えていたときは、確認の裏で同じ文書の別の保存が始まると（Finder からフォルダを開いた、など）、控えが新しい版に置き換わった。その版への上書きを断っても、先に出ていた確認への同意で上書きされた（`consentToOverwriteOneVersionIsNoConsentForALaterOne`）。

シンボリックリンク

- パスがシンボリックリンクなら、リンクの先を置き換えてリンクは残す。
- リンクの先の場所は `realpath` で求め、カーネルがたどった先と同じファイル（デバイスと inode）であることを確かめる。`realpath` だけでは、カーネルが拒むパスを別のファイルに解決することがあり、開いていないファイルに保存が書き込んだ。ファイル自身のリンクだけでなく、途中のフォルダのリンクも同じ（2026-12-27、レビューの指摘。`current → file/../other` で `file` が通常のファイルのとき、`realpath` は `other` の中のファイルを返す）。実パスを求める処理は `FileReplacer.followed` の 1 か所で、カーネルが拒むパスは失敗させる。書いている間に拒まれるようになったときも、競合にはせず、理由を付けて失敗させる。内容の照合も同時に合わなくなっていたときも同じ（照合の結果より先に、パスを見直す）（`aPathTheKernelRefusesLeadsToNoFile`、`aPathThatIsRefusedWhileSavingFails`）。
- 基準の版との照合は、パスではなく、実際に置き換える実体に対して行う。
- 置き換えの直前に保存先を解決し直す。別の実体を指していたら、確認済みの上書きでも置き換えずに競合にする（置き換えると、今そのパスが指しているファイルには何も書かれないまま保存済みになる）。
- ふつうの保存は、書くときにパスが指しているファイルへ書く。1 つのファイルのために頼まれた保存（「保存して開く」）は、そのファイルを渡し、置き換える実体がそれと違えば何も書かない（`FileReplacer.replace` の `onlyAt`。`aSaveThatIsMeantForOneFileReplacesNoOther`）。書くのは渡されたパス（実パス）なので、途中のフォルダのリンクが後から変わっても、別の場所へは行かない。
  - 同じファイルかどうかは、保存が置き換えるものの実パス（`FileReplacer.target`）で比べる。先のないリンクは、リンク自身が置き換わるので、そのフォルダの実パスと名前で表す。前は、分からないときに元のパスをそのまま返していた。元のパスは指す先が変わっても同じ文字列なので、フォルダが別のフォルダへのリンクに差し替わったとき、そこにあった先のないリンクを、確認なしで通常のファイルに置き換えた（2026-12-27、レビューの指摘。`aSaveThatIsMeantForOneFileReplacesNoLinkToNothingElsewhere`、`editsAreNotSavedIntoAFolderThatTookThePlace`）。求められないときは、一致とみなさず失敗させる。
- 先のないリンクは、通常のファイルで置き換える（リンクは残らない）。リンクはすでに何も指しておらず、本文は開いたパスに残る。
- ファイルを作る（先のないリンクを置き換えるのを含む）のは、保存を頼まれた時点でパスが指していた場所だけ（`FileReplacer.creationPlace`。2026-12-27、レビューの指摘と、その対応中に見つけた同じ原因のもの）。確認を出している間、git を待つ間、書いている間に、文書のフォルダが別のフォルダへのリンクに差し替わることがあり、そのまま書くと、そこにあった先のないリンクが確認なしで通常のファイルになった。違う場所になっていたら書かず、編集はタブに残り、「ディスク上で削除されました」と出る。もう一度保存すると、今の場所に作る（`aFileIsMadeAgainOnlyWhereItWasWhenTheSaveWasAskedFor`、`aFileIsMadeOnlyInThePlaceThatWasGiven`）。頼まれた時点の場所が分からず（フォルダが先のないリンクになっていた、など）、書くときには分かるときも、同じ場所とみなさない。書くときに場所が分からなければ、上書きの確認は出さず、理由を付けて失敗させる（`aSaveIsNotMadeWhereNobodyCouldTellItWouldBe`、`aPathThatLeadsNowhereByTheEndFails`）。そこに在るファイルを置き換えるときは、場所ではなく内容の照合で決める。
  - 作ってよいか、どこに作ってよいかは、1 つの値（`FileReplacer.Creation`。どこでも、この場所だけ、作らない）で `replace` まで渡し、保存を始めるときと、作る直前の両方で見る（2026-12-27、レビューの指摘）。先に確かめるだけだと、書き始めたときに在ったファイルが、書いている間に消えたか先のないリンクに変わったときに、確かめた条件が効かなかった（`aFileThatGoesAwayWhileSavingIsMadeOnlyWhereItMayBe`、`aFileThatGoesAwayWhileTheTextIsWrittenIsNotMadeByASaveThatWaited`）。

未保存の判定

- 未保存は、本文の変更、ディスクが基準の版と違うと分かっていること、文字コードか改行が保存時と違うこと、のどれか。
- ディスクが基準の版と違うと分かっている間（外部変更の通知を出している間、「自分の編集を残す」を選んだ後）は、本文を保存時の内容に戻しても、書くか再読み込みするまで未保存のまま（未変更として扱うと、ディスクの内容が違うのに保存が成功を報告する）。
- 本文が保存時と同じかは UTF-16 のコード単位で比べる。Swift の `==` は正準等価なので、`é` を `e` と結合アクセントに書き換えた編集が「変更なし」になる。

ディスク変更の検知

- 監視の通知では、まず更新日時・サイズ・inode・権限を比べ、違うときだけ内容を比べる。内容が基準の版と同じなら何もしない。
- 内容が違うとき、未編集の文書は再読み込みし、編集中の文書は通知を出すだけにする（編集を捨てない）。

本文から導くもの（`Document`。テストは `DocumentTests`）

- 本文の変更はテキストストレージのデリゲートで数える。IME の未確定文字列は `textDidChange` を送らない。エディタ側で別の数え方を足さない。
- ディスクから本文を入れ替えたら undo の履歴を消す。残すと、前の本文の範囲を指す undo が新しい本文を壊す（`undoHistoryIsDroppedWhenTheTextIsReplacedFromDisk`）。
- ディスクから本文を入れ替えたら、行頭の表を作り直す。入れ替えは編集の通知を通らないので、差分更新だけでは古いまま残る（`lineIndexFollowsEditsAndIsRebuiltOnReload`）。
- 字句解析の結果と「保存時の内容に戻った」の判定は、始めた後に本文が変わっていたら捨てる。`editVersion` を比べる（`tokensForAnOlderTextAreDropped`）。

文書を手放す経路（`Workspace`。テストは `WorkspaceUnsavedTests`）

- タブを閉じる、すべて閉じる、フォルダを切り替える、終了する、のどれも、先に未保存の編集を確認する（`resolveUnsaved`）。確認する相手がいないときは閉じない。
- 確認をすべて済ませてから保存する。キャンセルか保存の失敗が 1 つでもあれば、どのタブも閉じない（`cancelWhileClosingAllKeepsEveryTabAndWritesNothing`）。
- 1 つのプロジェクトの中でのフォルダの切り替えは、確認が済むまで何も変えない（2026-12-27 から、別のフォルダを開くと新しいプロジェクトになるので、アプリがこれを呼ぶのは、まだ何も開いていないプロジェクトだけ）。先にフォルダを選び直すと、単独で開いたファイルの記録が消える（`switchingTheFolderAsksFirstAndTouchesNothingOnCancel`）。
- 確認が返った後は、対象のタブがまだ開いているかを確かめてから動く。確認の表示中にほかの処理が走りうる（`tabClosedWhileADialogIsUpIsNotClosedAgain`）。保存も同じ。確認の間に閉じたか名前を変えたタブは保存しない（保存すると、古い名前のファイルが復活する。2026-12-26、レビューの指摘。`aTabThatIsGoneByTheAnswerIsNotSaved`）。そのタブを理由に、ほかのタブを閉じる操作や終了を止めることもしない（`aTabThatIsGoneByTheAnswerDoesNotStopTheClosing`）。
- 通知の「再読み込み」は、利用者が押したことが破棄の同意になる。文字コードを指定した開き直しは、未保存の間は何もしない。
- セッションは、復元している間は書かない（途中の状態で上書きしない）。
- テキストのファイルは、タブが初めてアクティブになったときに読む（2026-12-26。`Workspace.activeTabChanged` → `Tab.load`）。セッションから戻した、まだ読んでいないタブには文書が無い。未保存の編集も、ディスクとの照合も、監視も、git の問い合わせも無い。カーソルの位置はタブが預かり、読む前に終了しても次のセッションへ渡す（`theFilesOfTheTabsBehindAreReadWhenTheyComeToTheFront`、`aRestoredDocumentOutsideTheFolderIsWatchedOnceItIsRead`）。1 度読んだ文書は、ほかのタブへ移っても、タブを閉じるまで保つ（`aFileThatWasReadIsNotReadAgain`）。
  - 起動してから初めて表示するまでの間に消えたファイルは、「読めない」と出る。すべてのタブを起動時に読んでいたときは、読んだ本文が残り、保存で作り直せた。編集は 1 つも失われないので、判定基準に当たらない。ファイルが戻れば表示する（`aFileThatGoesAwayBeforeItIsReadIsShownWhenItIsBack`）。
- ウィンドウを閉じる操作も、終了の確認（`prepareToQuit`）を通る。メインのウィンドウは 1 つだけの `Window` シーンなので（ほかのシーンは設定の `Settings` だけ）、閉じるとアプリが終了に進む。2026-12-29 から、ほかにもウィンドウがある間は、閉じるのはそのウィンドウだけ（下の「複数のウィンドウ」）。
  - アプリ上で確認（2 回）: 未保存の編集があるままウィンドウを閉じると、アプリは終了せず、保存の確認が出る。その間、ファイルは書き換わらず、編集は残っている。
  - 上の確認の時点（仮のウィンドウ）では、確認が出るときにウィンドウは既に閉じていた。今は `WindowCloseGuard` が閉じる操作を断り、終了を要求する（テストは `closingIsRefusedAndReportedInstead`、`theGuardComesBackAfterTheDelegateWasSetAgain`。確かめているのは、デリゲートが「閉じない」と答えて要求を 1 回出すことまで）。確認がウィンドウの残ったまま出ることは、実行中のアプリで確かめた（2026-12-29、1 回。閉じるボタンと同じ `performClose` を送った）。キャンセルするとウィンドウがそのまま残ることは、コードからの推論で、アプリでは確かめていない。
  - 未確認: 実行中のアプリで、「閉じる」のメニューがこの経路を通ること（テストは、デリゲートへの問い合わせを直接呼んでいる）。SwiftUI がデリゲートを付け直す時点があるか。

エディタに入る文字列（`CodeTextView`。テストは `LineEndingInputTests`）

- 貼り付け、ドロップ、`insertText`、`replaceCharacters`（検索バーの置換、IME の未確定文字列）で CR を正規化する（`pastedCarriageReturnsAreNormalized`、`typedAndReplacedCarriageReturnsAreNormalized`）。
- undo の登録（`shouldChangeText`）でも同じ正規化をする。登録した長さと実際に挿入した長さがずれると、undo が隣の文字まで消す（`undoAfterANormalizedPasteRestoresTheTextExactly`）。
- 行単位の編集コマンドは、undo の登録と変更の通知を伴う 1 つの置換（`CodeTextView.replace`）を通す。
- エディタは、ウィンドウに入った時点で、ほかのビューが入力先を持っていなければ入力先になる（`EditorController.takeKeyboardIfUnclaimed`）。エディタのビューがウィンドウから外れる（エディタのないタブ、プレビューだけの表示）と、入力先はウィンドウ自体に落ち、戻っても復帰しなかった。起動直後も入力先がなく、クリックするまで入力できなかった（アプリ上で確認）。編集中のテキスト欄や、利用者がクリックしたビューアからは奪わない。判定は 1 回分遅らせる。前のタブのビューアが入力先を持ったまま、同じ更新の中で後から外れるため（テストは `theEditorTakesTheKeyboardWhenItComesOnScreenAndNobodyHasIt`、`theEditorDoesNotTakeTheKeyboardFromAnotherView`、`theEditorTakesTheKeyboardWhenTheViewThatHadItLeavesInTheSameUpdate`）。
- 行へ移動するとき（検索結果、行へ移動、差分からファイルを開く）は、その行までの配置を済ませてから位置を求める（2027-01-01。`EditorController.reveal`、`aLineOfALongTextThatWasJustOpenedIsInTheMiddle`）。本文は必要な所から順に配置されるので、開いたばかりの長いファイルでは、まだ配置していない行の位置が見積もりになる。400 行の 300 行目でも、その行が画面に出ない所へ移っていた。先頭から配置する分、大きいファイルの末尾へ最初に移るときは待つ（約 1 MB で 0.25 秒、上限に近い 19 MB で 4.1 秒。2 回目からは 1 ms 未満）。
- 折りたたみは表示だけのもので、本文を変えない。保存・検索・git は本文を読むので、隠れた行もいつもどおり扱われる（`savingWritesTheHiddenLinesToo`）。折りたたみで守ること（2026-12-27、利用者の決定。テストは `EditorFoldingTests`、`FoldsTests`）:
  - 隠れた行の内容が消えるか置き換わる編集は、1 回目は開くだけで、本文を変えない。選択は残り、もう一度の操作で行う。内容が消えない編集（行の移動、字下げ、コメント化）は、開いてそのまま行う。判定は、すべての編集が通る `CodeTextView.shouldChangeText` の 1 か所（`anEditThatWouldTakeHiddenLinesShowsThemFirst`、`editsThatKeepTheTextAreMadeAtOnce`、`typingNeverChangesWhatIsNotOnScreen`）。
  - 1 つの操作が、いくつもの編集に分かれて届くことがある（選択が複数の部分に分かれているとき、AppKit は部分ごとに尋ねる）。1 つ目を止めたときに開くので、2 つ目からは見えている本文への編集になり、止まらない。そのため、部分に分かれた選択は、どの部分も隠れていない状態にしか置かない。選ぶときに開き、畳むときに隠れるなら、選択をやめてカーソルを見出しの行に置く（2026-12-27、レビューの指摘。`aSelectionInPartsIsOpenedBeforeItIsEdited`）。引用符やダッシュをまとめて変えるコマンドも、1 つずつの編集になる。変える箇所が全部分かった時点（`handleTextCheckingResults`）で、隠れているものがあれば開いて止める（`substitutionsShowHiddenLinesFirst`）。
  - 切り取りと貼り付けは、AppKit に渡す前に、入口で止める。途中で止めると、空の取り消しが残ってやり直しが消え、切り取りではクリップボードも変わる（同じレビュー。`aCutOrPasteThatIsHeldUpLeavesNoTrace`）。
  - 取り消しとやり直しは止めない。止めると、その次の取り消しが記録したときの本文と合わなくなる（`undoGoesThroughFoldedLines`）。
  - 日本語入力の変換を、隠れた行を含む選択の上で始めたときも、開くだけにして、変換を取り消す（`setMarkedText`。テストは上の 1 つ目の `compose`）。変換の途中の文字は隠さない。それを隠す範囲は畳まない。カーソルが離れるときに AppKit が文字を消して入れ直すので、消すほうだけが止まり、同じ文字が 2 つ残った（同じレビュー。`whatIsBeingComposedIsNotFolded`）。
  - 編集が及んだ範囲（隠れた行、見出しの行の改行、見出しの行を 2 つに分ける改行）は開く。及ばない範囲は、前と同じ行を隠し続ける（`hiddenLinesAreNeverOtherLines`）。隠れた最後の行に改行が無ければ、その直後に足された文字も同じ行なので、及んだとみなす（同じレビュー。`whatIsAddedToTheLastLineOpensIt`、`whatIsAddedToAHiddenLastLineIsShown`）。
  - ディスクから読み直したときは、新旧の本文の違いを 1 つの編集とみなす。変わった箇所は、畳まれたまま隠れない（`whatChangedOnDiskIsShown`）。
  - カーソルと選択の端は、隠れた行に入れない。検索の一致、行への移動、対応する括弧の行き先が隠れているときは開く（`theCursorGoesOverWhatIsFolded`、`whatIsLookedForIsOpened`）。「選択範囲内をすべて置換」を止めると、AppKit は文書全体の一致を選び直す。もう一度行うと、選択の外まで置き換わった。検索バーは置き換えの前に選択を外すので、そのときの選択を控え、止めたら、その操作が終わるまで元の選択を保つ。操作が終わったかどうかは、処理中のイベントが同じかで見分ける。後回しの処理で消すだけでは、待っていた次のキー入力が先に届き、元の選択が消された（`CodeTextView.putAside`。2026-12-27、再レビューの指摘。`replacingInTheSelectionStaysInIt`、`afterAReplacementWasHeldUpSearchingGoesOn`）。検索バーが選ぶ範囲は、次に置き換える範囲そのものなので、伸び縮みさせず、隠している範囲を開いてそのまま選ぶ。検索バーだけが `selectedRanges` で選ぶ（キー、マウス、「すべてを選択」は通らない。macOS 27.3 で呼び出しを記録して確かめた。同じレビュー。`whatIsFoundIsSelectedAsItIs`、`whatIsReplacedIsWhatWasFound`）。
- 本文を直接書き換えるコマンドは、エディタが入力先のときだけ実行する。キーの入力先が検索欄や別のウィンドウのとき、背後の文書を書き換えない（`Workspace.canPerform`、`ShortcutDispatcher`。テストは `textCommandsNeedTheEditorsFocus`、`keysAreLeftAloneWhenTheirCommandCannotRun`）。

### 見送る

- 拡張属性、グループ、ACL を個別に写す処理と、その失敗の警告。何が保たれるかは、採用した置き換え方式の実測を下の節に書く。
- 一時ファイルから、フォルダが継承させた ACL を外す処理（書き込み中の本文を他の利用者が読める窓が残る）。
- ACL で一時ファイルを消せないときの後始末（ACL の付け替え、切り詰め）。
- 隣に一時ファイルを作れないときに、システムの置き換え用フォルダを使う経路。単一ファイルだけ許可されたサンドボックスのためのもの。サンドボックスを足すときに入れる。
- 先のないリンクの先を作る処理（リンクを手でたどる）。上の「通常のファイルで置き換える」にした。
- システムコールを差し替えて失敗を注入するテストの仕組み。
- 通知が文書そのものを指すとき、日時・サイズ・inode が同じでも内容を比べる処理。見逃すのは、同じ inode に書き直して日時まで戻した変更だけ。その場合も、保存時の内容の照合が競合を見つけるので、上書きはしない。
- 所有者、`st_flags`、ハードリンクの他の名前。前の実装でも引き継いでいない。
- 照合が済んでから入れ替えるまでの間（システムコール数回分）に入った書き込みを見つける仕組み（2026-12-13、レビューの指摘）。入れ替えで退いた旧版を照合してから消す方式になり、`replaceItemAt` に任せている属性の引き継ぎを自前で持つことになる。保存の直後、基準の `stat` を取るまでの間の書き込みも同じ扱い。この場合、次の保存は内容の照合で競合になるので、上書きはしない（通知の再読み込みは 1 回遅れる）。
- 開いた後で、文書のパスが、基準の版と同じ内容の別のファイルを指すリンクに変わったときの確認（同じレビュー）。保存はリンクの先を書く（上の「シンボリックリンク」のとおり。照合はリンクの先に対して行い、内容は基準の版と同じ）。
- 文書のフォルダが、同じ名前の別のフォルダ（リンクではない実物）に入れ替わったときの見分け（2026-12-27、レビューの対応中に確かめた。以前からの動き）。実パスが同じなので、同じファイルとみなす（ファイルは場所で決める）。中身のあるファイルは内容の照合で競合になるが、先のないリンクは、上のとおり通常のファイルで置き換わる。「保存して開く」も同じ。
- 書いている間に文書のフォルダが動かされたときの、一時ファイルの後始末（同じく以前からの動き）。保存は失敗し、元のファイルは変わらないが、書いた本文の入った `.TamuCode-*.nosync` が、動いた先のフォルダに残る。
- `RENAME_EXCL` に対応しないファイルシステムでは、無かった保存先への置き換えは、直前の確認の後の `rename` になる（確認の後に作られたファイルは上書きされうる）。この経路は未検証。
- 文字コードの変換で、同じ文字の別の表現に変わる文字を断る処理（2026-12-13、レビューの指摘。実測して見送り）。変換（`allowLossyConversion: false`）が成功するのに、読み直すと別のコードポイントになる文字は、次の 2 種類だけだった（macOS 27.2。基本多言語面の全文字と、基底文字に結合文字・異体字セレクタ・ZWJ などを続けた組を総当たり）。
  - Shift_JIS の 7 文字: `〜`（U+301C）→ `～`、`−`（U+2212）→ `－`、`—`（U+2014）→ `―`、`‖`（U+2016）→ `∥`、`¢` → `￠`、`£` → `￡`、`¬` → `￢`。JIS と CP932 の対応の違いで、書かれるバイト（`〜` なら 0x8160）はその文字の Shift_JIS の符号そのもの。EUC-JP、ISO-2022-JP、Latin-1 には無い。
  - 結合文字の合成: `か` と濁点 → `が`、`e` と U+0301 → `é`（正準等価。4 つの文字コードとも）。
  - 落ちる文字は無かった。異体字セレクタ、ZWJ、合成形の無い結合（`か` と半濁点）は、変換が失敗して既存の確認（UTF-8 で保存するか）に進む。ディスクから読んだ文字が別の文字で書き戻される組も無かった（4 つの文字コードの全バイト列）。
  - 断ると、Shift_JIS のファイルに `〜` を打つたびに保存が止まり、選べるのはファイル全体を UTF-8 に変えることだけになる。内容は失われていないので、判定基準に当たらない。保存の後、エディタの本文とディスクは上の文字の分だけ違う（読み直すとディスクの表現になる）。
- 折りたたみと折り返しで見送ったもの（2026-12-27）: 畳んだまままとまりごと移動・削除する操作。畳んだ状態と、タブごとの折り返しの切り替えを、次の起動まで残すこと。言語の構文や括弧による範囲、範囲を選んで任意に畳むこと、Markdown の下線形式の見出し。隠れた行の変更マーカー（先頭の行には出さない）。桁数を指定した折り返し。隠れた長い行の幅の分だけ、横のスクロールが残ること。隠れた行を含む選択を、マウスで別の場所へ動かすと、移動にならず写しになること（元の行の削除は上の規則で止まり、本文は消えない。再レビューが画面外の模擬のドラッグで確かめた。実際のマウスでは確かめていない）。隠れた行を含む選択に、システムの作文ツールを使ったときの動き（確かめていない。いくつもの編集に分かれて届くなら、2 つ目からは止まらない）。日本語入力の変換の途中で、入力側が置き換える範囲を指定し直し、それが隠れた行に及んだときの動き（2026-12-27、再レビューの指摘。メソッドを直接呼ぶと、変換の前の文字と確定した文字が両方残る。実際の日本語入力がそうした範囲を渡す経路は見つかっていない。見つかったら、`setMarkedText` の事前の確認を、範囲が指定されたときにも行う）。
- 表示している文書がディスク上でテキストでなくなったとき（バイナリや、大きすぎるファイルに置き換わった）、画面が替わる前に届いたキーを止めること（2026-12-28、レビューの指摘）。未編集の文書だけで起き、入るのは同じ文書で、ほかのファイルは変わらない。保存しても書かれない。
- 折りたたみの速さで見送ったもの（2026-12-27、レビューの指摘。値はレビューが最適化したビルドで測ったもの）: 数万か所を畳んだまま行う最初の「すべて置換」（5 万か所で約 1 秒）。大きいファイルの末尾で最初に畳むときの、先頭からの配置（5 万行で約 0.3 秒、10 万行で約 0.6 秒。2 回目からは数 ms）。ポインタを行番号の欄に置いたまま、とても大きいファイルを編集したときの、畳める範囲の探し直し（約 2,000 万文字で 0.14〜0.21 秒）。
- 読めるのに、同じ文字コードでは書き戻せない文字（同じ実測で分かった。レビューの指摘ではない）。Shift_JIS に 148 字（先頭バイト 0x85〜0x88 と 0xEB。`⑴` `❶` `㎟` `♤` `ゔ` `︵` など）、EUC-JP に 258 字（`①` `Ⅰ` `㎜` `㈱` `㍉` など）ある。こうした文字を含むファイルは、ほかの場所を編集しただけでも、保存のたびに「UTF-8 で保存するか」を聞かれる（保存は断られるので、内容は変わらない）。Shift_JIS の IBM 拡張の文字（`髙` の 0xFBFC など）は、同じ文字の別の符号（0xEEE0）で書き戻される。

### 保存で保たれるもの（実測）

置き換えは、保存先があるときは `FileManager.replaceItemAt`、ないときは `renamex_np` の `RENAME_EXCL` で行う（`FileReplacer`。先のないリンクを置き換えるときだけ `rename`）。属性を個別に写す処理は持たず、`replaceItemAt` に任せる。macOS 27.2 の APFS で、2 つの方式を比べた（2026-12-10）。

| 項目 | `replaceItemAt`（採用） | `rename` と権限の写し |
| --- | --- | --- |
| 権限（0755、0600） | 保たれる | 保たれる |
| 拡張属性（Finder タグ、独自の属性） | 保たれる | 失われる |
| 検疫の属性（quarantine） | 失われる | 失われる |
| ACL | 保たれる | 失われる |
| 作成日 | 保たれる | 変わる |
| inode | 変わる | 変わる |
| ハードリンクの他の名前 | 古い内容のまま | 古い内容のまま |
| パスがシンボリックリンク | 失敗する（リンクも先も無傷） | リンク自体が置き換わる |
| 読み取り専用のファイル（0444） | 失敗する（元は無傷） | 置き換わる |
| 書き込めないフォルダ | 失敗する（元は無傷） | 失敗する（元は無傷） |

- `replaceItemAt` は、属性を一時ファイルに写してから `renamex_np` の `RENAME_SWAP` で 2 つのファイルを入れ替え、元の内容になった一時ファイルを消す（デバッガで呼び出しを確認）。入れ替えは原子的で、保存先が存在しない瞬間はない。
- パスがシンボリックリンクのときは、先に実体を求めてから `replaceItemAt` に渡す。リンクのパスを渡しても失敗するだけで、リンクは置き換わらない。
- 読み取り専用のファイルは保存できない（前の実装は置き換えていた）。編集は残るので、権限を変えてから保存し直す。
- 置き換えを拒む ACL（`deny delete`）が付いたファイルは保存できない。このとき `replaceItemAt` が先に ACL を一時ファイルへ写すので、一時ファイル（`.TamuCode-….nosync`）が消せずに残る（実測）。後始末は見送っている。
- inode が変わるので、ファイル単位の監視は保存のたびに張り直す。
- exFAT のボリュームでも確かめた（`TAMU_TEST_VOLUME=<マウント先> swift test --filter 'FileReplacerTests|DocumentFileTests'`）。置き換え、競合の検出、シンボリックリンクの扱い、拡張属性と作成日の引き継ぎが APFS と同じように動き、一時ファイルも `._` で始まるファイルも残らなかった。exFAT には権限がないので、権限を保つテストと、読み取り専用で失敗することを確かめるテストだけが落ちる（権限を変えても効かない）。
- 未検証：ネットワークボリューム、他の利用者が所有するファイル。

## Quick Open とパレット

### 持ち込む

- 検索ごとに世代番号を持ち、今の世代でない結果は捨てる。
- 表示中の候補が今の検索語の結果でない間、Return とクリックは何もしない（検索語を変えてすぐ Return を押すと、前の検索語のファイルが開いた）。
  - 「届いた結果が古いか」と「表示中の候補が今の検索語とフォルダのものか」は別に持つ。同じ検索語のまま一覧を作り直している間は、表示中の候補で Return が効く。
- 結果と操作は、検索語とフォルダの両方が今のものと一致するときだけ有効にする。フォルダを切り替えたら、一覧、表示中の候補、実行中の検索をすべて捨てる（前のフォルダの候補が、新しいフォルダの同じ相対パスを開いた）。
- クリックは行番号ではなく、表示した項目そのものと、その行を描いたときのフォルダを渡す（行を描いた後に一覧が変わると、隣のファイルが開いた）。
- ファイル一覧は、フォルダで最後に完成したものを、新しい一覧が置き換えるまで使い続ける。ファイルの変更は「古い」の印を付けるだけで、一覧も、作成中の結果も捨てない（捨てていたときは、変更が続く間 Quick Open が使えなかった）。別のフォルダで始めた作成の結果は捨てる。
- 作り直しを始めるのは、古い一覧での検索（一覧が入れ替わった後の出し直しを含む）と、作成の完了時（作成中に、その作成に入らない変更の後で検索があったとき）だけ。変更の通知だけでは始めない。
- 作り直した一覧が前と同じ内容なら、表示中の候補を出し直さない（選択行の維持を持たないので、出し直すと選択が先頭に戻る）。同じかどうかは UTF-8 のバイト列で比べる。
- 一覧が上限（20 万件）で切れたら、切れたことを知らせる（黙って候補から漏らさない）。
- 「行へ移動」に打たれた数は、どんな値でも受ける。行と桁は、足し引きの前に本文の範囲に収める。整数の最小値や最大値を打つと、計算があふれてアプリが落ち、すべてのタブの未保存の編集が失われる（2026-12-13、レビューの指摘。コードを読んで確かめた。落ちるテストは、テストの実行ごと止めるので走らせていない。`goToLineRevealsLineAndColumn`、`revealSelectsTheLineColumnAndLength`）。

### 工程 3（画面）で守る

- 行は添字ではなく項目をキャプチャする。添字を読む行は、一覧が縮むと古い添字で再実行されてクラッシュした。`PaletteView` の行は項目を持ち、行の識別も項目で行う。クリックは項目と、描いたときのフォルダを `PaletteModel.accept(_:drawnFor:)` に渡す。
- 検索結果の行も、描いたときのフォルダを持つ。フォルダが変わった後のクリックは何もしない（同じ相対パスが別のファイルを指す）。

### 見送る

- 結果が届く前の Return を保留し、届いたら実行する仕組み。候補が出てから押し直す。
- 候補を出し直したときに、選択を同じ項目と同じ画面上の行に保つ処理。出し直したら先頭を選ぶ。
- 項目の識別を UTF-8 のバイト列で行う処理。クリックは項目そのものを渡すので、別のファイルは開かない。
- 行のコンテナをフォルダで識別して、押している途中のフォルダ切り替えを無効にする処理。コマンドの行だけに関わり、どのフォルダでも同じコマンドが実行される。
- 完了順をランダムに入れ替える性質テスト。順序を固定するテストだけを持つ。
- git のインデックスに残っていて、ディスクには無いファイル（ツリーで名前を変えた元の名前、外で消したファイル）を、候補から外す処理（2026-12-13、レビューの指摘）。候補に出て、選ぶと、読めないタブが開く。そのタブは保存できないので、ファイルは作り直されない。

## 検索

### 持ち込む

- 行と桁は、エディタと同じデコード（文字コードの判定、改行の正規化）をした本文で数える。git の出力の行番号は使わない（CR だけの改行で行がずれた）。
- バイナリの判定はエディタと同じ規則 1 つだけを使う（先頭 8,000 バイトに NUL。BOM があれば対象外）。
- シンボリックリンクはたどらない。ファイルは、開いたフォルダからの相対パスで、途中のリンクも拒んで開く（リンクに置き換わったフォルダが、開いたフォルダの外を読ませた）。
- 大きすぎて読まなかったファイルは数えて知らせる（「一致なし」と区別する）。
- ファイルはマップせずに読む（走査中に他のプロセスが切り詰めるとクラッシュする）。
- 検索語が変わったかは、UTF-16 のコード単位で比べる。文字列の `==` では、`é` と、`e` に結合アクセントを続けたものが同じになり、検索し直さなかった（照合は 2 つを区別する。2026-12-13、レビューの指摘。`aQueryThatOnlyChangesTheFormOfACharacterIsSearchedAgain`）。
- 新しい検索は、実行中の検索を git のプロセスごと止める。古い検索やフォルダの結果は、届いても使わない（`SearchModel`。テストは `newSearchStopsTheRunningOneAndDropsItsResult`、`switchingTheFolderDropsResultsAndSearchesThere`）。

### 見送る（計測で必要になったら足す）

計測の結果は `docs/measurements.md` の「プロジェクト検索」。列挙してから全部を照合する方式は、逐次では遅く、ファイルの走査を並列にして合格ラインに入った。下の 3 つは足していない。

- `git grep -l` による候補の絞り込みと、それを上位集合に保つための追加パターン（大文字小文字の畳み込み、他の文字コードのバイト列、UTF-16 と ISO-2022-JP の目印）。
- バイナリと判定したファイルを覚えて飛ばすキャッシュ。
- プレビューの着色で、表示範囲より前の一致を数えて打ち切る処理。行全体の一致を 1 回列挙して、表示範囲と重なる部分だけを着色する。
- 検索語を変えた直後に、前の検索語の結果を押せなくする処理（2026-12-13、レビューの指摘）。押すと、その結果のファイルと行が開く（別のファイルは開かない）。検索パネルを隠している間のファイルの変更は、パネルを出し直しても検索し直さない（検索語を打ち直すと検索する）。git を使えるかどうかが変わったとき（許可、取り消し、導入）は、探すファイルの決め方が変わるので、パネルが出ていなくても検索し直す（2026-12-30、レビューの指摘。`whatWasFoundBeforeGitWasAllowedIsLookedForAgain`）。

## Git と監視

### 持ち込む

- `/usr/bin/git` は実行しない。
- 2.45.1 より古い git は使わない（`onlyARecentGitIsUsed`。2026-12-30、レビューの指摘）。下の守りのうち 2 つは git の側の機能で、知らない git は黙って読み飛ばす。リポジトリに見えるだけのフォルダを断る `safe.bareRepository` は 2.38 から、ディスク上のリモートで動く git が自分で取得しないことは 2.45.1 から。2 つ目は 2.39.4 や 2.40.2 などにも入ったが、系列ごとには見分けない（Apple の 2.39.5 も使わない）。
- git を起動するのは、リポジトリが、ふだんの設定しか持たないか、利用者が許可したときだけ（`GitPermissions`。2026-12-30、公開前のレビューの指摘。確認の仕方は利用者の選択）。リポジトリの設定には、git に実行させるコマンドを書ける（`core.fsmonitor`、`filter.*`、`diff.*.textconv`、フックなど）。`.git` ごと受け取ったフォルダでは、開いただけでそれが動いた（`nothingThatARepositoryNamesIsRunUntilTheUserAllowsIt`）。
  - 関門は、git を起動するただ 1 か所（`GitClient.process`）にある。素通りするのは、関門自身の 2 つの問い合わせ（場所を尋ねる `rev-parse` と、名前だけの `config --list`）で、どちらも設定が何であっても、何も起動しない（実測）。
  - 危ない設定ではなく、害の無い設定の名前を並べる（`onlyWhatIsKnownIsHarmless`）。clone とふだんの操作で付く設定は、確認なしで動く（手元の 29 個のリポジトリでは、尋ねるものは無かった）（`anOrdinaryRepositoryIsNotAskedAbout`）。知らない設定は尋ねる。1 つずつ打ち消す方式は、名前を選べる `filter` と `diff`、サブモジュールの設定、通信の設定を塞ぎきれない。
  - `.git` の中では動かさない（`gitIsNotRunInsideAGitDirectory`。2026-12-30、直した後の見直しで見つかった）。git は、`.git/modules` と `.git/worktrees` の下を、何を指定してもリポジトリとして扱う。そこへのリンクが作業ツリーにあると、関門は外側のリポジトリを見て許可し、git は中の設定で動いた。
  - `.git` の中のリンクは、どこにあっても尋ねる（`aLinkThatLeadsOutOfTheGitDirectoryIsAskedAbout`、`aLinkIsAskedAboutWhereverItIs`。同じ見直し）。git はリンクの先に書くので、切り替えの記録（ブランチの名前が入る）が、利用者のファイルに書き足された。git が書く所を挙げて見る方式はやめ、見なくてよい所（サブモジュールの `modules`、`hooks`、オブジェクトのフォルダ、`lfs/objects`）だけを飛ばす（2026-12-30、再レビューの後の見直し）。挙げる方式では、`logs` を `LOGS` と書いたもの（ディスクは区別しない）、別の作業ツリーのもの、`worktrees/x` と `objects/info` のリンクを見落とした。`.git` 自体が別のリポジトリを指すときも尋ねる。切り替えると、そちらのブランチが変わる。サブモジュールと、2 つ目の作業ツリーの `.git` は、行き先がこのフォルダを知っていれば尋ねない。
  - 参照の保管先（`extensions.refStorage`）は、ディスクのどこでも指せるので尋ねる。reftable のリポジトリも、値を見ないので 1 回尋ねる。
  - リモートがディスク上の別のリポジトリのとき、そこで動く git に取得をさせない（`aRemoteOnTheDiskFetchesNothingOnItsOwn`。同じ見直し）。切り替えと fetch に `GIT_NO_LAZY_FETCH=0` を渡していたので、同梱されたリモートの設定のコマンドが動いた。変数を渡さなければ、手元の git だけが取りに行く。
  - git に自動の片付けをさせない（`maintenance.auto=false`、`fetch.writeCommitGraph=false`。`gitDoesNotTidyUp`。同じ見直し）。片付けは fetch の後に走り、部分クローンでは切り替えの後にも走る。使われなくなった作業ツリーの残りを消すので、`.git/worktrees/x` が外のフォルダへのリンクだと、その中身が消えた。片付けは、利用者が自分で動かす git に任せる。
  - 許可は、git ディレクトリの場所と、それがどれか（inode と作成日時）に付ける。`.git` が別の場所を指しているだけのフォルダでは、そのフォルダの場所も合わせて付ける（`whatIsAllowedIsNotForAFolderThatOnlyLeadsThere`。同じ見直し）。`core.hooksPath=.husky` のような設定は、フォルダの中のコマンドを指す。許可済みのリポジトリを指す `.git` を置くだけで、そのフォルダのフックが動いた。同じ場所に来た別のリポジトリには効かない（`whatIsAllowedIsKeptAndIsForThatRepositoryAlone`）。許可した後に設定が増えても、もう尋ねない。設定かフックが変わるか、近くに `.git` が出来たら、見直す（`whatChangesIsLookedAtAgain`）。
  - 許可が記録されるのは、利用者に見せたものと、押した時点のリポジトリが同じときだけ（`whatHasChangedSinceItWasShownIsAskedAboutAgain`。2026-12-30、レビューの指摘）。パネルには、許可するリポジトリの場所と、後から変わった設定にも許可が及ぶことを出す。許可は、設定の画面でまとめて取り消せる（`whatIsAllowedCanBeTakenBack`）。
  - 覚えた答えを使うのは、読むだけの呼び出しを動かすときだけ。リンクの増減は、見張っている設定・フックには表れない。リポジトリを書き換える呼び出し（切り替えと fetch）の前には、必ず調べ直す（`aLinkThatComesLaterIsNotWrittenThrough`。同じレビュー。後から置かれたリンクの先に、切り替えの記録が書き足された）。調べてから git が書くまでの間に置かれたものは、見つからない。尋ねている間も調べ直すので、リンクを消せば、開き直さなくても使える。
  - 設定を読めないか、`.git` の中に調べられない所があるリポジトリでは動かさない（`whatCannotBeLookedAtKeepsGitFromRunning`、`aLinkInAFolderThatCannotBeListedIsNotWrittenThrough`。同じレビュー）。一覧できないフォルダの中でも、git は名前でファイルを開ける。その中のリンクが見つからないまま許可になり、切り替えで外のファイルに書き足された。その答えは覚えず（直しても、アプリを開き直すまで戻らなかった）、パネルには「確認できなかった」と出す。調べている間に消えたファイルは数えない（git は、いつもファイルを作っては消す）。関門の問い合わせに git が 10 秒答えなければ、これと同じに扱う（設定のファイルの場所に名前付きパイプがあると、git は待ち続ける。`aRepositoryThatGivesNoAnswerIsNotWaitedForForEver`）。
  - git ディレクトリの形をしたフォルダを、リポジトリとして扱わない（`safe.bareRepository=explicit`）。そういうフォルダは、clone したものの一部でありうる（`aFolderThatLooksLikeAGitDirectoryIsNoRepository`）。本物の bare リポジトリを開いても、Git の表示は出ない（以前から同じ）。
  - サブモジュールは別のリポジトリなので、中を調べさせない。どのコミットにあるかだけを見る。切り替えも、利用者の全体設定にかかわらず、中へ進まない（`--quiet` も要る。変更の一覧を出すために、中で git を起動するため）。中の未コミットの変更は、変更の一覧に出ない（`gitDoesNotGoIntoASubmodule`）。
  - 作業ツリーが `.git` のあるフォルダと違う場所を指していたら尋ねる（`aWorkTreeSomewhereElseIsAskedAbout`）。
  - 確認の画面は Git の 2 つのパネルに出す。ダイアログにはしない（閲覧と編集は、許可が無くてもできるため）。設定の名前は、フォルダを作った人が書いたものなので、1 行に切って、そのまま出す。開いているフォルダとは別のリポジトリ（中に置かれた別のリポジトリなど）のファイルには、印も blame も黙って出さない。それを開けば尋ねる。
  - 設定 `askBeforeGit` で、どのリポジトリでも尋ねるか、尋ねずに動かすかに変えられる（`theUserChoosesWhereToBeAsked`）。尋ねない設定では、リポジトリの設定のとおりに何でも動く。
- git には、作業する場所を `-C` だけで伝える。アプリが git のコマンドの中（フック、エイリアス、`git rebase -x`）から起動されると、そのコマンドのリポジトリを指す環境変数（`GIT_DIR`、`GIT_WORK_TREE`、`GIT_INDEX_FILE` など）を引き継ぐ。そのままでは、すべての呼び出しが、ブランチの切り替えも含めて、開いているフォルダではなくそのリポジトリに向かう。引き継いだ環境から、場所を指す変数を外す（`GitClient.environment`。2026-12-13、レビューの指摘。`gitIsNotPointedElsewhereByWhatTheAppWasStartedWith`）。
- 読むだけの呼び出しは、外へ通信しない。オブジェクトを省いて clone したリポジトリ（部分クローン）では、足りないオブジェクトが要るたびに、git が自分でリモートへ取りに行く（blame、古いコミットの差分）。設定で fetch を入れていなくても通信が起き、問い合わせの抑止も期限も掛からない。`GIT_NO_LAZY_FETCH=1` で止め、その呼び出しは失敗させる。取りに行ってよいのは、fetch と、ブランチの切り替え（利用者の操作で、取らないとファイルを書けない）だけ（同じレビュー。`aReadDoesNotFetchWhatAPartialCloneLeftOut`、`aFetchAndASwitchStillBringWhatAPartialCloneLeftOut`）。
- git の標準出力と標準エラーは、届いたほうから読む。片方を読み切ってからもう片方を読むと、読まれないほうのパイプが埋まり、git が待ち続ける（切り替えの拒否は、上書きされるファイルをすべて標準エラーに並べる。同じレビュー。`aLotOfErrorOutputDoesNotHoldUpTheAnswer`）。
- 出力をパースする呼び出しは、利用者の設定に対して形式を固定する（`log` の署名表示・文字コード・参照名の書き方、`diff` のハンクの結合・textconv・外部ツール・色）。`log` の項目とコミットは NUL で区切る（件名は改行以外のどの文字も持てる。区切りに使っていた制御文字が件名にあるコミットは、一覧から落ちた。2026-12-13、レビューの指摘。`logIgnoresTheDecorationSetting`、`aSubjectWithControlCharactersIsListedWhole`）。差分マーカー用の `diff` は一時フォルダの中で、全体設定を読ませずに実行する。
- インデックス版を取れなかったとき、「追跡されていない」と「取得に失敗した」を区別する（`GitDiff.IndexLookup`）。
- 取りこぼしの通知（`MustScanSubDirs` など）はパスを信用せず、配下全体を変更として扱う（`FileChanges`）。
- ファイル単位の監視は、置き換えのたびに、通知する前にパスを開き直す（`SingleFileWatcher`）。ファイルの見張り方が変わったら（監視を付けた、開き直した、フォルダの監視に任せて外した）、どれも通知が届いたのと同じに扱う（0.2 秒後に、もう一度開き直してからファイルを見る）。届く前だった通知は、前の監視と一緒に消える（2026-12-26、レビューの指摘。`aChangeIsNotLostWhenTheWatchersAreSetUpAgain`、`aFileThatIsGoneWhenTheWatchersAreSetUpAgainIsFollowed`、`aFileIsLookedAtWhenTheFolderTakesOverWatchingIt`）。テキストを初めて読んだ直後も同じで、どの監視に入るかによらず見直す。読み始めてから監視を付けるまでに置き換わったファイルを、その監視は知らない（`aChangeRightAfterTheFirstReadIsSeen`）。フォルダの中のファイルへのリンクに置き換わったときは、個別の監視を付けないが、フォルダの監視も何も知らせない（2026-12-27、レビューの指摘。`aLinkIntoTheFolderRightAfterTheFirstReadIsSeen`）。
- 変更の一覧とコミットの行は、描いたときのリポジトリの最上位を持ち、今も同じときだけ、差分やファイルを開く（2027-01-01、レビューの指摘。別のリポジトリでは、同じパスが別のファイルになる。`aRowOfTheGitPanelsOpensItsFile`、`theFilesOfACommitGoWhenTheRepositoryIsAnotherOne`）。UTF-8 として正しくない名前は、表示のためだけに直し、その名前では差分もファイルも開かない（`ChangedFile.isExact`、`aNameThatIsOnlyForShowingOpensNoOtherFile`）。
- 前に来たタブは、監視の知らせが無くても、その場でディスクと照らす（ファイルの情報を 1 回読むだけ。`Workspace.cameToFront`）。どの監視からも見えない変わり方がある（監視するものが無い間に戻ったファイル、フォルダの外のリンクが、フォルダの中の別のファイルを指すようになった。2026-12-26、レビューの指摘。`aFileThatComesBackAsALinkIsFollowed`）。差分の表示から戻ったときも、前に来たことになる。アクティブなタブは変わらないので、タブの切り替えだけを見ると漏れる（同じレビュー。`aFileIsLookedAtWhenTheDiffInFrontOfItGoes`）。
- git はメインスレッドの外から呼ぶ（`GitClient` はブロックする）。git ディレクトリの場所もそうする。アプリ側の呼び出しは、`DocumentEnvironment.live`（インデックス版の取得、差分マーカー、blame）、`GitGraphModel.Snapshot.read`（ブランチの一覧もここ）、`GitGraphModel.loadFiles`、`GitGraphModel.loadChanges`（変更の一覧だけ）、`DiffModel.load`、`WorkspaceEnvironment`（ブランチの切り替えと fetch もここ）、`PaletteModel.buildListing`（`FileIndex.build`）、`SearchModel.run`（`ProjectSearch.run`）の中だけにある。メニュー（コミットの右クリック、ステータスバーのブランチ）は、開くときに git を呼ばず、最後の読み取りで得たものから作る。コミットを含むブランチも、グラフの一覧から求める（`Commit.branches(containing:in:)`。`theBranchesThatHaveACommitAreFoundInTheList` が git の答えと比べる）。
- 変更の一覧と差分を読む呼び出し（`GitChanges`）は、インデックスを書き換えない。アプリは git ディレクトリを監視していて、その変更でコミットグラフと変更の一覧を読み直す。読むだけの呼び出しがインデックスを書くと、読み直しが自分自身を呼び続ける。`status` は `--no-optional-locks` で止まるが、`diff` はそれだけでは書き換えた（git 2.54 で実測）。`diff.autoRefreshIndex` も切る（`readingTheChangesLeavesTheIndexAlone`）。
- 分割インデックス（`core.splitIndex`）のリポジトリでは、git が読むたびに共有部分（`.git/sharedindex.*`）の日時を更新する（`--no-optional-locks` でも止まらない。git 2.54 で実測）。この通知はリポジトリの変更として数えない。数えると、アプリ自身の読み取りが次の読み直しを呼び続ける。ステージした内容は `index` に書かれるので、変更は取りこぼさない（2026-12-13、レビューの指摘。`aSharedIndexThatWasReadIsNotAGitChange`、`readingARepositoryWithASplitIndexIsNotTakenForAChangeOfIt`）。オブジェクト・ロック・共有インデックスの判定は、パスのうち git ディレクトリの中の部分だけで行う（上位に `objects` という名前のフォルダがあるリポジトリで、git の変更をすべて見落としていた。`aRepositoryBelowAFolderNamedObjectsIsFollowed`）。
- git が答えたパスからは、git が付けた改行 1 つだけを取る（`GitClient.path`）。フォルダの名前は改行で終わることがあり、すべて取ると別のパスになる。前は表示だけの問題として見送っていたが、最上位は、切り替えの間に保存を待たせるかどうかを決めるようになった（2026-12-26、レビューの指摘。`aFolderWhoseNameEndsWithALineBreakIsNamedWhole`）。
- パスがフォルダの中かどうかは、`FilePath.isBelow` で比べる（同じレビュー）。区切りの `/` はバイトで見つけ、フォルダの部分は文字列の `==`（正準等価）で比べる。片方だけでは足りない。
  - `hasPrefix` は文字で比べるので、結合文字で始まる名前は、前の `/` と合わせて 1 文字になり、自分のフォルダの中に無いことになる。保存が切り替えを待たず、フォルダをゴミ箱へ移すときに中のファイルの未保存の編集を確認しなかった（`aNameThatStartsWithACombiningMarkIsBelowItsFolder`、`aNameThatStartsWithACombiningMarkIsInTheRepositoryToo`、`theFilesOfAFolderAreItsOwnWhateverTheirNamesStartWith`）。
  - バイト列だけで比べると、「プ」や「é」のように書き方が 2 通りある文字で外れる。`URL` は分解した形で返し、ツリーの一覧、監視の通知、git は、ディスクにある形のまま返す（`aFolderIsTheSameHoweverItsNameIsWritten`、`theFilesOfAFolderAreItsOwnHoweverItsNameIsWritten`、`theFoldersAreRecognizedHoweverTheirNamesAreWritten`）。
- 変更の一覧のパスは、リポジトリの最上位からの相対パス。開いているフォルダはその下位のことがあるので、一覧と差分の呼び出しはすべて最上位のフォルダで実行する。パスは `--literal-pathspecs` で渡す（`f[1].txt` がパターンとして `f1.txt` に一致した。`pathsAreCountedFromTheTopOfTheRepositoryWhateverFolderIsOpen`、`aNameIsNeverReadAsAPattern`）。
- git が無視するパスの一覧（`GitChanges.ignored`。ファイルツリーが暗く表示する）も、インデックスを書き換えない（同じテスト）。無視されたフォルダはフォルダ 1 つとして受け取り、中身を数えない（`node_modules` を歩かない。`anIgnoredFolderIsNamedAloneAndIgnoredFilesOneByOne`）。この呼び出しだけは最上位ではなく開いているフォルダで実行する。パスを git に渡し返さず、ファイルツリーのパス（開いているフォルダから始まる）と突き合わせるため。リポジトリの読み取り（`GitGraphModel.Snapshot.read`）の中で読むので、git を呼ぶ場所は増えていない。
- 無視されたパスを読み直すのは、リポジトリが変わったときと、ツリーが表示しているフォルダで項目が増減したとき、`.gitignore` が書かれたときだけ。ファイルを保存しただけでは、リポジトリ全体の読み直しは走らない（`aNewEntryOrAnIgnoreFileReadsTheRepositoryAgain`）。
- ファイルを保存すると、変更の一覧だけを読み直す（`git status` を 1 回。`GitGraphModel.refreshChanges`）。サイドバーの Git のアイコンに出す変更ファイルの数と、ファイルツリーの印のため（数は 2026-12-12、印は 2026-12-30 の利用者の依頼。それまでは「保存では git を起動しない」だった）。読むのは、リポジトリで、サイドバーが出ていて、Git のパネルが出ていないとき（出ているときは全体の読み直しが走る）で、変わったパスが git ディレクトリの外かつ無視されたパスの外に 1 つはあるときだけ。1 秒待ってから読み、同時に走るのは 1 つ。その間に届いた変更は、終わった後の 1 回にまとめる。サイドバーを出し直したときも 1 回読む（`aSavedFileReadsTheListOfChangesAloneForTheCountOnTheIcon`、`changesThatComeWhileTheListIsReadAreAnsweredByOneMoreRead`、`aFolderThatIsNoRepositoryIsNotAskedForItsChanges`）。
- ファイルツリーの未コミットの印（名前の色と、行の右端の文字。変更を含むフォルダは点）は、変更の一覧から作る（`ChangedFile.marks` → `GitGraphModel.changeMarks`。2026-12-30）。印のために git を起動しない。リポジトリの最上位から数えたパスを絶対パスにして、ツリーのパスと文字列の `==`（正準等価）で突き合わせる（`theMarksAreFoundByThePathsOfTheFileTree`）。消したファイルはツリーに行が無いので、フォルダだけに印を付ける。フォルダの色は、中で一番強いもの（競合、変更と削除、新規の順）にする。ファイル自身の印は、フォルダの後に付ける（フォルダのあった場所にファイルを置くと、同じパスに両方が当たる）（`aChangeIsMarkedOnTheFileAndOnTheFoldersItIsIn`、`whatDiffersFromTheLastCommitHasItsColorAndItsLetter`）。
- 同じフォルダのまま所属するリポジトリが変わったら、変更の一覧は、全体の読み直しのものを使う。その間に一覧だけを読んだ結果は、後から始めたものでも、前のリポジトリのもの（2026-12-30、レビューの指摘。`theChangesAreThoseOfTheRepositoryTheFolderIsInNow`）。
- 変更の一覧は、全体の読み直しと一覧だけの読み直しのうち、後から始めたほうの結果を使う（一覧専用の世代。`theListOfTheReadThatStartedLastIsShown`）。一覧だけの読み直しは、全体の読み直しの世代を進めない（進めると、実行中の全体の読み直しが捨てられ、グラフが古いまま残る）。無視されたフォルダ（`.build`、`dist`、`node_modules` など）の中での増減は数えない。その中のものも無視されるので、git の答えは変わらない。ツリーの一覧は読み直す。ビルドが無視されたフォルダへ書き続けても、git を起動し続けない（`whatComesAndGoesInsideAnIgnoredFolderDoesNotReadTheRepositoryAgain`）。
- 変更の一覧の行も、描いたときのフォルダを持つ。フォルダが変わった後のクリックは何もせず、フォルダを切り替えたら開いていた差分は閉じる（`theDiffBelongsToTheFolderItWasOpenedIn`）。
- 差分は `tabs` に入らない読み取り専用の表示で、表示中はアクティブなタブの代わりに出る。その間、コマンドは裏のファイルに届かない（保存、本文を書き換えるコマンド、プレビューの切り替えは無効。「タブを閉じる」は差分を閉じ、裏のタブの未保存の確認も出さない）。判定は `Workspace.shownTab` の 1 か所で行う（`theDiffStandsInFrontOfTheActiveTabAndCommandsDoNotReachBehindIt`）。エディタのビューは、エディタのないタブと同じくウィンドウから外れ、入力先を持たない。
- メインスレッドの外から戻る結果は、今も有効かを確かめてから使う。コミットグラフは最新の読み取りかどうか（`snapshotOfThePreviousFolderIsDropped`）。フォルダを切り替えたら、前のフォルダのリポジトリの表示はすぐ消す。
- インデックス版の取得の失敗（`.failed`）は覚えず、次の機会（編集したとき、タブが前に来たとき）に取り直す。「追跡されていない」（`.absent`）だけを覚える（`failedIndexLookupIsAskedAgain`、`anIndexLookupThatFailedInFrontIsMadeAgainTheNextTime`、`untrackedFileIsRememberedAsSuch`）。
- コミットグラフ（`git log` とレーンの計算）は、そのパネルが出ている間の読み取りでだけ読む（`GitGraphModel.graphWanted`。2026-12-26）。2026-12-30 に変更の一覧とパネルを分けた（利用者の要望）ので、変更の一覧を見ている間も、コミットグラフを見ながらファイルを保存したときも、履歴は読まない（`theWholeRepositoryIsReadAgainForASavedFileOnlyWhileTheGitPanelIsShown`）。パネルを出すと読み直すので、隠れている間に古くなってよい。履歴が長いリポジトリでは時間がかかり、前は、ブランチ名と変更ファイルの数もその後に出ていた（値は `docs/measurements.md`）。読んでいない間は、コミットが無いのではなく「読み込み中」と出す（`theCommitGraphIsReadOnlyWhileItsPanelIsShown`、`aLookWithoutTheGraphKeepsTheOneThatWasRead`）。最初の読み取りが終わるまでは、「Git リポジトリではありません」とも出さない（`aFolderIsNoRepositoryOnlyOnceItWasLookedAt`）。
- リポジトリが変わったとき、変更マーカーのためにインデックス版を取り直すのは、アクティブなタブの文書だけ。ほかの文書は「古い」の印を付け、次にアクティブになったときに取り直す（コミット 1 回で、開いているタブの数だけ git を起動しない。`theIndexIsAskedAboutTheTabsBehindWhenTheyComeToTheFront`）。取得の途中だった結果は捨てる（`aDocumentBehindAsksAboutTheIndexWhenItComesToTheFront`）。裏の文書がディスクの変更で読み直されたときも同じで、本文はすぐ入れ替え、git への問い合わせは前に来るまで待つ（ブランチの切り替えは、インデックスと多くのファイルを同時に変える。`aFileThatChangedBehindIsAskedAboutWhenItComesToTheFront`）。取り直すのは、裏にいる間にリポジトリかファイルが変わったときと、前の問い合わせが失敗したときだけ。答えが届く前にタブを行き来しても、問い合わせを重ねない（`comingBackBeforeGitHasAnsweredDoesNotAskAgain`）。blame も一緒に取り直す（画像などのタブが前にある間、エディタは前の文書を持ったままなので、取り直さないと古い注記が残る。`theBlameIsAskedForAgainWhenTheIndexChangedBehindAnotherTab`）。
- フォルダの監視に入らない文書（単独で開いたファイル、リンクの先）に、ファイル単位の監視を付ける。文書を閉じる、フォルダを切り替える、フォルダの通知が届く、アプリが前面に戻る、のたびに合わせ直す（`Workspace.syncFileWatchers`）。タブを開くか切り替えたときは、前に来た 1 つだけを合わせ直す（`syncFileWatcher(of:)`。すべてだと、50 ファイルの場所を調べるだけで約 6 ms 掛かる。`docs/measurements.md`）。テストは `documentOutsideTheFolderIsWatchedOnItsOwn`。
  - ファイルが無い間は、監視するものが無い。消えた通知から 0.2 秒後（直前の通知とまとめて処理したときは、もっと早い）にもう一度開き、それより後に戻ったファイルは、タブを切り替えるかアプリが前面に戻ったときに見る（2026-12-26、レビューの指摘。`aFileThatWasGoneForAWhileIsFollowedAgain`）。同じタブを見続けている間は、戻ったことに気づかない（見送る）。フォルダの外のリンクが指す先だけを変えたときも同じ。
- 通知はまとめてから処理し、待ち時間は延ばさない（`KeyedThrottle`。フォルダの通知は全体で 1 つ、ファイル単位の通知は文書ごと）。全体で 1 つのタイマーを延ばす方式は、変わり続けるファイルが他の文書の確認を止めた。文書ごとの目印は `Tab.id`。オブジェクトのアドレス（`ObjectIdentifier`）では、閉じたタブと同じアドレスに次のタブが作られることがあり、新しいタブの通知が、閉じたタブの待ちにまとめられて消えた（2026-12-27、レビューの指摘。`theLookOfAClosedTabIsNotTakenForThatOfAnother`）。
- アプリが前面に戻ったら、監視を張り直し、開いている文書をすべて確かめ直す（`Workspace.appBecameActive`）。削除されてから作り直されたファイルの変更は、通知では届かない。

### リポジトリを書き換える呼び出し（2026-12-12）

リポジトリを書き換える git の呼び出しは、ブランチの切り替えと fetch の 2 つだけで、どちらも `GitBranches` にある。ほかの呼び出し（ブランチの一覧、blame を含む）は読むだけで、インデックスも書かない（`listingAndBlamingLeaveTheIndexAlone`）。

- ブランチの切り替え（`GitBranches.switchTo` ← `Workspace.switchBranch`）は、作業ツリーとインデックスを書き換える。**強制は一切しない。** `--force`、変更の破棄、stash は使わない。git が断ったら何も変わらず、git の文言をそのまま利用者に出す（`aSwitchThatWouldOverwriteChangesIsRefusedAndChangesNothing`、`whatGitRefusesIsReportedAndOneSwitchRunsAtATime`）。ブランチ名は名前として渡し、`-` で始まる名前は渡さない。
- git は、放っておくと、無視しているファイルを黙って上書きする。今のブランチで無視されていて、切り替え先が追跡しているファイル（ローカルの設定ファイルなど）がそれに当たる。無視されたフォルダも、切り替え先で追跡されたファイルの場所にあれば、中身ごと消す。`--no-overwrite-ignore` を付けて、ほかのファイルと同じく断らせる（2026-12-13、レビューの指摘。`aSwitchDoesNotWriteOverWhatIsIgnoredHere`、`aSwitchToARemotesBranchDoesNotWriteOverWhatIsIgnoredHere`）。
- 未保存の編集がある間は切り替えない。git はエディタの中だけにある編集を知らず、切り替えた後に保存すると、別のブランチのファイルを古い内容で上書きする。保存するよう伝えて、何もしない（`aBranchIsNotSwitchedWhileThereAreUnsavedEdits`）。
- 切り替えは 1 つずつ。実行中の 2 回目は無視する。行やメニューは描いたときのフォルダを持ち、フォルダが変わった後の結果は使わない（`aSwitchThatEndsAfterTheFolderWasChangedSaysNothing`）。切り替えた後のファイルの変更は、既存のディスクの変更への追従が取り込む。切り替えが終わったら、監視の通知を待たずに、開いている文書をすべてディスクと照らす（2026-12-13、レビューの指摘）。git が断ったときも照らす（フックは、ファイルを書き換えた後で失敗することがある）。切り替えの実行中に打った編集は、ディスクが変わっていれば、外での変更の通知が出て、保存は競合になる（`theDocumentsAreLookedAtAgainWhenASwitchHasEnded`）。
- 切り替えの実行中の保存は、git が終わるのを待ってから行う（2026-12-26。`Workspace.save` → `BranchSwitch.waiting`）。保存した後で git が同じファイルを書くと、文書は保存済みなので、切り替え後の照合で黙って読み直され、保存した内容が消える。待つのは、git が書きうるファイル（リポジトリの最上位の下）だけ。すべて保存も同じ（`aSaveWaitsForTheSwitchAndIsMadeWhenItHasEnded`、`saveAllWaitsToo`、`aFileOutsideTheRepositoryIsSavedAtOnce`、`aSaveThatWaitsIsMadeAlsoAfterTheFolderWasSwitched`）。
  - リポジトリの中かどうかは、保存が実際に書く場所（`FileReplacer.place`）で決める。開いたときのパスだけで決めない（2026-12-26、レビューの指摘）。開いた後に、ファイルかその上のフォルダが、リポジトリの中へのリンクに変わりうる。場所が分からないとき（先の無いリンク）と、最上位が分からないときは待つ（`aFileWhosePathLeadsIntoTheRepositoryByNowWaits`、`aFileWhosePlaceCannotBeToldWaits`、`everySaveWaitsWhileTheTopOfTheRepositoryIsNotKnown`）。判定は、すべての保存が通る `Workspace.write` で行い、確認を出した後にもう一度行う（`aPathThatChangesWhileAQuestionIsUpIsLookedAtAgain`）。
  - 終わったら、ディスクと照らしてから書く。git が書き換えたファイルは競合になり、上書きの確認が出る（`aSaveThatWaitedAsksBeforeItWritesOverTheOtherBranchsFile`）。切り替え先に無いファイルは作り直さない。編集はタブに残り、「ディスク上で削除されました」と出る。もう一度保存すると作る（`aSaveThatWaitedDoesNotMakeAFileTheOtherBranchDoesNotHave`）。保存を頼んだ時点で既に「削除されました」と出ていたファイルは、作り直すのが頼まれたことなので作る（`aSaveOfAFileThatWasKnownToBeGoneMakesIt`）。ただし、作るのは頼まれた時点の場所だけ（上の「シンボリックリンク」。`aSaveThatWaitedIsNotMadeInAnotherFolder`）。場所そのものが無くなっていて書けないときは、理由を知らせる（`aSaveOfAFileWhoseFolderIsGoneSaysSoOrMakesIt`）。照らすのは 1 つずつ、書く直前と、その保存の確認（上書き、UTF-8）の後に行う。先のファイルの確認を出している間に、後のファイルが消えることがある（`aFileThatGoesAwayWhileAnotherIsAskedAboutIsNotMadeAgain`）。上書きの確認の間に消えたときも、待った保存は、上書きに同意されていても作らない（`aFileThatGoesAwayWhileItIsAskedAboutIsNotMadeByASaveThatWaited`。待っていない保存は、上の「競合の検出」のとおり作る）。
  - 同じタブに何度も保存を頼めるので、頼まれた内容（作り直してよいか、その場所、「保存して開く」の条件）は、依頼 1 つずつの値（`Workspace.SaveRequest`）として、頼まれた時点で控え、混ぜない（2026-12-27、レビューの指摘。新しい依頼で前の依頼を置き換え、項目ごとに引き継いでいたときは、どちらの依頼でも認められない保存ができて、別のフォルダの先のないリンクを通常のファイルに置き換えた。後の依頼の条件が崩れて、前の依頼まで消えることもあった）。書く直前と、確認の後のたびに、まだ行える依頼を選び直す。1 つでも残っていれば、保存を 1 回だけ行う。上書きの確認も 1 回（`aFileThatIsGoneIsMadeWhenOneOfTheSavesWasToMakeIt`、`oneOfTheSavesThatStillStandsIsEnough`、`aSaveThatIsOffWhileTheUserIsAskedLeavesTheOther`、`aSaveThatWaitsIsNotLostWithOneThatIsMadeAtOnce`）。断られたとき、書けなかったとき、本文が読み直されたときは、残りの依頼でやり直さない（`whatBecameOfTheSaveGoesForAllThatWereAskedFor`）。待ちの一覧の外にある依頼（閉じるために集めている途中のもの、順番を待っているもの）にも効くように、保存が終わるたび（書けた、断られた、書けなかった）に `Document.endedSaves` を進め、それより前の依頼は使わない（2026-12-27、レビューの指摘。次のファイルの確認の裏で git が終わり、待っていた保存が断られた後、閉じるための保存がもう一度尋ねるか、確認なしで保存して閉じた。`whatBecameOfTheSaveThatWaitedGoesForTheClosing`、`aFileThatWasDealtWithMeanwhileIsNotAskedAboutAgain`）。確認に「はい」と答えたら、それが一番新しい言葉なので、その保存は続ける。後の確認でキャンセルしたら、閉じるためだけの保存は行わない（`aCancelAfterGitHasEndedSavesNothingForTheClosing`）。閉じるときの保存が頼まれた時点は、「保存する」と答えたときで、最後の確認が済んだときではない。答えたときに切り替えの実行中なら、次のファイルの確認の裏で git が終わっても、待った保存として扱う（`aFileThatWentWhileTheNextWasAskedAboutIsNotMadeAgain`）。
  - 切り替えには期限が無い（途中で打ち切ると作業ツリーが半端に残る）。始めてから 10 秒たっても終わらなければ、待っている保存を今すぐ行うかを尋ねる。待つと答えたら、次に保存するまで尋ねない。閉じる・終了・すべて保存の途中で、別の確認の裏でそう答えたときも、同じ操作の中ではもう尋ねない（2026-12-28、レビューの指摘。`whatWasAnsweredBehindAnotherQuestionIsNotAskedAgain`、`saveAllDoesNotAskAgainEither`）。今すぐと答えたら、その切り替えが終わるまで、保存は待たない（承知の上で、上の消え方が起きうる）（`afterALongWaitTheUserCanSaveWithoutTheSwitchHavingEnded`、`aLongSwitchIsNotAskedAboutWithoutASaveThatWaits`）。
  - 閉じる・終了・名前の変更などの前の保存は待てないので、その場で尋ねる。待つと答えたら、タブは閉じず、git が終わってから保存する（`closingATabAsksAtOnce`、`aTabThatWasNotClosedIsSavedWhenTheSwitchHasEnded`）。待たせるのは git が書きうるファイルだけで、一緒に閉じるほかのファイルはすぐ保存する（`onlyWhatGitMayWriteWaitsWhenAllAreClosed`）。
  - 「今すぐ」は、待っているすべての保存への答え。尋ねるきっかけになったタブの分だけでなく、前から待っていた分も、その場で 1 回ずつ行う。書けなかった分と断られた分は、待ちに戻さない（`nowMakesTheSavesThatWereWaitingBefore`、`aSaveThatWasNotMadeNowIsNotMadeUnaskedLater`）。閉じるときの確認から「今すぐ」と答えたときは、前から待っていた分を先に行う。別のファイルの保存ができずに閉じるのをやめても、前に頼まれた保存は落とさない（`aSaveThatWaitedIsMadeThoughTheClosingEndsAtAnotherFile`）。「保存しない」と答えたファイルの保存は、前に頼まれていても行わない（`aFileThatIsNotToBeSavedIsNotAmongThoseThatAreSavedNow`）。
  - 要らなくなった保存は、待ちの一覧から外す（一部は同じレビューの指摘）。残すと、その後に打った内容が、頼まれていないのに保存される。外すのは、書いた後、タブを閉じた後、本文がディスクの内容に置き換わった後（「再読み込み」など。`Document.loads` で見分ける）。書くものが無い保存は、初めから待たせない（`aSaveThatWasMadeIsNotMadeAgainWhenTheSwitchEnds`、`whatIsTypedAfterATabWasKeptOpenIsNotSavedUnasked`、`reloadingGivesUpTheSaveThatWaits`、`aDocumentThatFollowedTheDiskIsNotSavedForWhatItHeldBefore`、`aSaveWithNothingToWriteDoesNotWait`、`aTabThatWasClosedWithoutSavingIsForgotten`）。保存を頼んだ後に続けて打った内容は、まとめて保存する。ただし、編集を取り消して保存済みの本文に戻った後の編集は、別の本文なので含めない（`Document.timesBegunAnew`。編集が文書に届く 1 か所で数え、それより前の依頼を使わない。`whatIsTypedAfterTheEditsWereTakenBackIsNotSavedUnasked`）。保存を頼んだ時点で、ファイルが消えたか、外で変わったとわかっていたときも同じ（`whatIsTypedLaterIsNotSavedUnaskedWhateverBecameOfTheFile`）。この場合は、頼まれた保存も行わず、タブは未保存のまま残る。例外にすると、元に戻っていたファイルに、頼まれていない内容を書いた。2026-12-30、レビューの指摘。
  - 確認を出している間に git が終わることがある。確認の画面は、イベントの処理から出したときはメインキューを回すので、終了の処理が確認の裏で走る。タイマーの Task から出したときは回さないので、git が仕事を終えていても、終了の処理はまだ来ていない（2026-12-26 にテストの中で両方を確認）。どちらの順でも、保存は 1 回だけ行い、同じ上書きの確認を 2 回出さず、消えたファイルを作り直さない（`aFileThatIsGoneWhenGitEndsBehindTheQuestionIsNotMadeAgain`、`aRefusedOverwriteIsNotAskedAboutAgainWhenGitEndedBehindTheQuestion`、`aFileGitTookAwayIsNotMadeAgainByNow`、`theQuestionIsNotAskedOnTopOfItself`、`whatWasAnsweredBehindAnotherQuestionIsNotAskedAgain`）。
- 切り替えるのは、利用者に示したリポジトリだけ（2026-12-26、レビューの指摘）。git は、実行したときの場所から上へたどって、見つけたリポジトリを切り替える。別のリポジトリの中にあるリポジトリの `.git` が、確認の間に動くと、外側のリポジトリが切り替わる。`git switch` の直前に最上位を読み直し、示したものと違えば実行しない（`onlyTheRepositoryThatIsMeantIsSwitched`、`aSwitchThatIsCalledOffLeavesNothingWaiting`）。最上位が分からないまま始めた切り替えは、開いているフォルダが最上位のときだけ実行する。
- 開いているフォルダがリポジトリの一部のときは、切り替える前に毎回確認を出す（2026-12-26、利用者の決定）。git の切り替えはリポジトリ単位で、開いているフォルダの外のファイルも変わる。下位だけを切り替える方法は無い。確認の間に、編集やフォルダの切り替えが起きていたら、切り替えない（`switchingAskedFromAFolderInsideTheRepositoryIsConfirmed`）。
- リモートのブランチを選ぶと、それを追跡する同名のブランチを作って切り替える（`git switch --track`。`switchingToARemotesBranchMakesOneOfItsOwnThatFollowsIt`）。同名のブランチが既にあるリモートのブランチは、一覧に出さない。
- fetch（`GitBranches.fetch` ← `Workspace.startFetching`）は、アプリが自分から外へ通信する経路。**利用者が設定で入れるまで、1 回も実行しない**（既定は切。`nothingIsFetchedUntilTheUserTurnsItOn`）。書き換えるのはリモート追跡の参照（`refs/remotes/`）とオブジェクトで、作業ツリーとリポジトリ自身のブランチは変えない（`fetchingBringsWhatTheRemoteHasAndLeavesTheWorkTreeAlone`）。届いたコミットに付いた新しいタグは加わることがある。既にあるタグは動かさず、消さない。
- fetch を、利用者の git の設定に任せない（2026-12-13、レビューの指摘）。素の `git fetch` は設定のとおりに動き、設定次第で、ローカルのブランチを動かし（宛先がローカルの refspec、ミラー）、タグやリモート追跡の参照を消す（prune）。アプリが自分で始める fetch は、そうしてはならない。取得元（今のブランチが追うリモート、無ければ `origin`）の refspec に、`refs/remotes/` の外へ書くものが 1 つでもあれば、fetch しない。prune は設定にかかわらず切る（`--no-prune`、`--no-prune-tags`）。サブモジュールへは進まない（`--no-recurse-submodules`。サブモジュールは別の設定を持つ）。取得を絞る設定（1 ブランチだけ、除外）はそのまま使う（`aFetchDeletesNothingWhateverIsSetToBePruned`、`nothingIsFetchedWhereTheSettingsWouldWriteOutsideTheRemotesBranches`、`theFetchGoesToTheRemoteTheCurrentBranchFollows`）。
- fetch は誰にも尋ねない。端末が無いので、認証の問い合わせは待ち続けるか、毎回ダイアログになる。git と ssh の問い合わせを環境変数で止め、60 秒で打ち切る（`aCallThatTakesTooLongIsEnded`。接続役の子プロセスが答えないときも戻る。git 2.54 は、止められると子の ssh も止めた。`aFetchWhoseConnectionHangsIsEnded`）。失敗は通知せず、次は 30 分後まで試さない。成功した次は 3 分後。前の fetch が終わってから次の待ちを始める。リモートが無いリポジトリでは何もしない。
- fetch は git ディレクトリに書くので、監視がリポジトリを読み直す（変化が無い回でも `FETCH_HEAD` が書き直される。git 2.54 で実測）。入れている間は、3 分ごとにリポジトリの読み直しが 1 回走る。読み直しは fetch を呼ばないので、輪にはならない。メニューの中身は、開くときにだけ作る（コミットのメニューは行の描画では作られず、ブランチのメニューは独立したビューで、カーソルの移動では作り直さない。2026-12-12 に回数を数えて確認）。
- blame（`Blame.read` ← `Document.scheduleBlame`）は、ディスク上のファイルについての答え。**未保存の編集がある間と、保存してから答えが届くまでは、何も出さない**（行がずれて別人の名前が出るため。`noNameIsGivenWhileTheTextHasUnsavedEdits`）。読むのは、エディタに出ている文書だけで、ファイル単位で 1 回。カーソルの移動では git を起動しない。読み直すのは、保存、ディスクからの読み直し、リポジトリの変更のとき。設定を切ったら git を起動しない（`gitIsAskedWhoChangedTheLinesOnlyWhileThatIsWanted`）。追跡されていないファイル、2 MB を超えるファイル、失敗は、黙って「なし」にする。注記は描くだけで、文書のストレージには入れない。

### 見送る

- Git の操作で見送ったもの（2026-12-12）: ブランチの作成・削除・名前の変更、pull・push・マージ、タグやコミットへの切り替え（detached HEAD）。未保存の編集を含めた blame（`--contents`）。fetch の間隔の設定、全リモートからの fetch、不要になったリモート追跡の参照の削除（`--prune`）。ブランチの一覧は、ローカルとリモートをそれぞれ 200 件まで（新しい順。別々に数えるので、リモートのブランチが多くてもローカルは落ちない。今のブランチは必ず出す。`manyRemoteBranchesDoNotPushOutTheRepositorysOwn`）。コミットを含むブランチの表示は、グラフが読んだ 1,000 件の中のブランチだけ。stash はブランチとして数えない（`aStashIsNoBranch`）。キーチェーンの確認ダイアログは、git の資格情報ヘルパーが出すもので、アプリからは止めていない。

- Git の画面からファイルを開くボタンで見送ったもの（2027-01-01、レビューの指摘）: 単独の CR を改行に含むファイルで、差分から移る行がずれること（git は CR を改行に数えない。`a\rb\rc\nd\n` では 2 行ずれる。合わせるには、改行を直す前の位置を別に持つ必要がある）。一覧の行のボタンを、ポインタを重ねずに読み上げから使うこと（行そのものが、読み上げからは押せない）。

- 2026-12-13 のレビューの指摘のうち、表示が古い・出ないだけのもの（内容は失われない。直すときは、起きた例を先にテストにする）:
  - 最初の読み取りが終わる前に届いた保存の通知は、変更の一覧の読み直しを起こさない（リポジトリかどうかがまだ分からない）。次の通知で直る。
  - `git status` が失敗すると、全体の読み直しでは「変更なし」と出る（一覧だけの読み直しでは、前の一覧を残す）。
  - `git worktree` で作った作業ツリーでは、ほかの作業ツリーでの変更（ブランチの作成など）は共通のディレクトリに書かれる。そこは監視していないので、次の読み直しまで出ない。
  - ローカルに `origin/x` という名前のブランチがあると、同じ名前のリモートのブランチへの切り替えを、git が曖昧として断る。`…/HEAD` で終わる名前のリモートのブランチは、一覧に出ない。
  - CR と LF が混在するファイルでは、エディタと git で行の数え方が違い、blame の注記がずれた行のものになる。blame を読んでいる間にディスクの内容が変わって元に戻ったときは、途中の内容についての答えが出る。エディタが画面から外れても、最後に出していた文書は blame を読み直す。
  - 外での変更で本文を読み直した後、インデックス版の取得に失敗すると、前の本文の変更マーカーが残る。
  - 実行権限だけの変更と、空の新しいファイルは、変更の一覧には出るが、差分は「差分はありません」になる。
- git の呼び出しが戻らない場合のうち、見送ったもの（2026-12-13、レビューの指摘）: git が終了した後も、その子プロセス（フックが起こした常駐のプロセスなど）が出力のパイプを持ち続けると、呼び出しは子の終了まで戻らない。時間切れで git を止めた後に残る子の後始末。fetch の前の読み取り（今のブランチ、リモートの設定）の期限（ローカルの読み取りだけで、通信しない）。
- 部分クローンで、手元に無いオブジェクトが要る表示（blame、古いコミットの差分）。取りに行かないので、出ない（上の「持ち込む」）。
- 切り替えの実行中の、ファイルツリーの操作を止める処理（2026-12-13、レビューの指摘。同じ指摘のうち保存は、上の「リポジトリを書き換える呼び出し」のとおり待たせる）。保存が待っていることの表示も無い（未保存の印が残るだけ。写しで測った切り替えは 0.1 秒以内に終わった）。
- サンドボックスで、開いたフォルダの外にあるリポジトリへの許可をもらう経路。サンドボックスを足すときに入れる。
- 無視されたパスの表示で見送ったもの（2026-12-12）: ツリーでまだ開いていないフォルダの中に後から増えた無視対象は、次にリポジトリを読み直すまで暗くならない（開いていないフォルダの増減は見ていないため）。`.git/info/exclude` と全体設定の除外ファイルの編集も、次の読み直しまで反映しない。Git のパネルを表示している間は、無視されたフォルダの中の増減でも読み直す（変更の一覧を最新に保つ読み直しで、無視の一覧のためではない）。
- ファイルツリーの未コミットの印で見送ったもの（2026-12-30、レビューの指摘。どちらも再現した）: 追跡しているファイルかフォルダの名前を、大文字小文字だけ変えて、中身も変えたときの印。git は前の書き方のパスを答えるので、ツリーのパスと合わず、印が付かない（Git のパネルには出る）。サイドバーを最小の幅にして 12 階層より深く開いたときの、印とアイコンの重なり（10 階層で、名前はもうほとんど見えない）。
- 差分で見送ったもの（2026-12-11）: 名前の変更の検出（削除と追加の 2 つとして出る）。UTF-8 以外のファイルの差分のデコード（読めない文字は置き換え文字になる）。開いている差分の自動更新（ファイルを選び直すと読み直す）。エディタの未保存の編集（差分はディスク上の内容を比べる）。2 万行を超える差分の続きと、8,000 バイトを超える行の続き（切ったことは表示する）。複数行にまたがる選択とコピー。ステージとコミットの操作。コミットグラフは、ファイルを保存しただけでは、Git のパネルを表示している間しか読み直さない（変更の一覧は、サイドバーが出ていれば保存で読み直す。上の「持ち込む」）。サイドバーを隠している間は、変更の一覧も追従しない。開いているフォルダがリポジトリの下位のとき、フォルダの外の変更は、次の読み直しまで一覧と数に入らない（監視の範囲外。2026-12-12）。

## ファイルツリーからの操作（2026-12-12）

ファイルツリーの右クリックから、ファイルとフォルダの作成、名前の変更、ゴミ箱への移動ができる。項目をツリーのフォルダへドラッグすると、そのフォルダへ移動する。ディスクへの操作は `FileOperations`（`TamuCore/Files`）の 1 か所で、確認・タブ・通知は `Workspace` がまとめる。本文の書き込みは今までどおり `DocumentFile.save` だけで、ここからファイルの中身は書かない。

### 持ち込む

- 作成は、既にあるものを置き換えない。同じ名前のファイル、フォルダ、先のないリンクのどれがあっても失敗する（`O_EXCL`。`makingNeverReplacesWhatIsThere`）。
- 名前の変更は、ほかの項目を置き換えない。拒むのはファイルシステム自身（`RENAME_EXCL`）で、先に存在を調べる方式にしない（調べた後に作られた項目を上書きする）。空のフォルダへの上書きも拒む（`renamingNeverReplacesWhatIsThere`）。大文字小文字だけの変更は、相手が自分自身のときだけ通す（`aNameCanChangeItsCaseOnly`）。同じファイルの別の名前（ハードリンク）は自分自身とみなさず、使われている名前として断る（ファイルシステムは、その名前の変更を成功と答えて何もしない。`theOtherNameOfAFileIsATakenName`）。
- 移動（ドラッグ）も、移動先の同じ名前の項目を置き換えない（名前の変更と同じ `RENAME_EXCL`）。自分自身と、自分の中のフォルダへは動かさない。別のボリュームへは失敗を報告し、コピーして消す経路は作らない（`movingNeverReplacesAndNeverGoesIntoItself`、`aMoveThatCannotBeMadeChangesNothing`）。移動元と移動先の両方が、開いているフォルダの中でなければ動かさない（外へ出るリンクのフォルダへも、そこからも）。
- 移動でも、タブは名前の変更と同じ経路で付いていく。未保存の確認、移動、開き直しは 1 か所（`Workspace.relocate`）にある（`aDraggedEntryMovesIntoTheFolderAndItsTabsFollow`、`movingAsksAboutUnsavedEditsAndCancelChangesNothing`）。
- ドラッグが運ぶのは、種類を示す空の印だけ。ファイルの URL や文字列を載せない（Finder へ落とすとフォルダの外へ持ち出され、エディタへ落とすとパスが本文に入る）。ほかのアプリには、どの操作も許さない。外からのドロップも、ほかの表からのドロップも受けない。何をドラッグしているかは `TreeEdit` が持ち、落とせるのは、このツリーで始まったドラッグを 1 回だけ。フォルダを切り替えたら捨てる（`whatWasPickedUpInTheTreeIsPutDownOnce`、`nothingFromOutsideTheTreeIsTakenAndTheOpenedFolderStays`、`aDraggedEntryGoesWhereItIsDropped`）。
- ドラッグ中の項目を、閉じたフォルダの矢印の上に少し置くと、そのフォルダが開く（中のフォルダへ落とせるようにするため。利用者の要望）。行は落とす先として 1 つのままで、矢印の上かどうかは行の中の位置で決める（`TreeRow.isOverArrow`）。開くだけで、閉じない（開いた後もドラッグは矢印の上にあるので、切り替えにすると閉じる）。待ちの途中で矢印を離れたとき、落としたとき、フォルダを切り替えたときは開かない。ドラッグしているフォルダ自身は開かない（`TreeEditHoldTests`、`aDragHeldOverAnArrowOpensTheFolder`）。
- ドラッグを一覧の上端か下端（28 pt の帯と、その少し外）に置いている間、一覧がその向きにスクロールする（画面外のフォルダへ落とせるようにするため。利用者の要望）。端に近いほど速い。一覧の横（エディタの上など）では動かない。ドラッグ中はアプリにマウスのイベントが届かないので、ポインタの位置はウィンドウに尋ね、ボタンが離れたことも自分で読む。落としたとき、フォルダを切り替えたとき、次のドラッグが始まったとき、ボタンが離れたときに終わる（`theListScrollsWhileTheDragIsHeldAtAnEdge`、`aDropASwitchOfFoldersOrANewDragEndsTheScrolling`、`theNearerTheEdgeTheFasterAndNothingAwayFromTheList`）。
- 削除はゴミ箱への移動だけ。ゴミ箱が受け取れないときは失敗を報告し、完全な削除には進まない（`whenTheTrashFailsTheFileAndItsTabStay`）。
- 名前は 1 つの項目の名前だけ。空、`.`、`..`、スラッシュや改行を含む名前は拒む（`aNameIsOneEntryOfAFolder`）。検査はスカラ単位で行う。スラッシュの直後に結合文字があると、Swift の文字としては `/` と等しくなくなり、検査を通って、別のフォルダに項目が出来た（2026-12-13、レビューの指摘。`aNameWithASlashHiddenInACharacterMakesNothingElsewhere`）。
- リンクは解決しない。操作は一覧に出たパスに対して行い、リンクの先は動かさない（`aLinkIsRenamedItselfNotWhatItPointsTo`、`aLinkIsChangedItselfAndTheFileItPointsToStays`）。
- 開いているフォルダの外は変えない。項目のあるフォルダの実パスが、開いているフォルダかその下のときだけ操作する（フォルダの外へ出るリンクは、一覧には出るが、その先は変えない）。開いているフォルダ自体も変えない（`nothingOutsideTheOpenFolderIsChanged`）。未保存の確認を出した後に、もう一度確かめる。確認の間に、フォルダが外へ出るリンクに変わりうる（2026-12-13、レビューの指摘。`whatChangedWhileTheQuestionWasUpIsLookedAtAgain`）。
- 古いパスを指すタブを残さない。保存は「保存先が消えていたら作り直す」ので、残したタブを保存すると古い名前のファイルが復活する。名前の変更とゴミ箱への移動は、対象のファイル（フォルダならその配下）のタブの未保存の編集を先に `resolveUnsaved` で確認し、キャンセルなら何もしない。名前の変更では、変更が成功してからタブを閉じ、新しいパスを既存の経路で同じ位置に開き直す。失敗したらタブはそのまま（`theTabsOfARenamedFileFollowItInTheirPlaces`、`theTabsOfFilesInARenamedFolderFollowIt`、`renamingAsksAboutUnsavedEditsAndCancelChangesNothing`、`aRenameThatFailsLeavesTheTabsOpen`、`throwingAwayAsksAboutUnsavedEditsAndCancelKeepsTheFile`）。
- 動かしたファイルと捨てたファイルの古いパスは、「閉じたタブを開き直す」に残さない（開き直すと、無いファイルのタブができ、保存で作り直される）。前から閉じていたタブの分も同じ（2026-12-30、レビューの指摘。後でその場所に出来た別のファイルが開いた。`theOldPathsOfClosedTabsAreForgottenToo`）。
- 行は項目と、メニューを作ったときのフォルダを渡す。フォルダが変わっていたら何もしない（`aMenuOfThePreviousFolderDoesNothing`）。入力中の名前は、フォルダを切り替えたら捨てる（`givingUpOrTypingNothingChangesNothing`）。
- 名前の入力中に一覧が変わっても（ファイルの増減、フォルダの開閉、git の読み直し）、入力欄の行は作り直さない。作り直すと入力欄が入力先を失い、打ちかけの名前が確定して、ファイルの名前が変わる（2026-12-26、ツリーを AppKit にしたときに、守る処理を外して確かめた。`theFieldKeepsTheKeyboardWhileTheTreeChangesAroundIt`）。
- クリックは、ボタンを押したときの行に効く。押したことで入力中の名前が確定し、離すまでに行がずれても、別の項目は開かない（`aClickMeansTheRowThatWasPressed`）。
- 入力欄は Return で確定、Esc で取り消し。ほかをクリックしたときも確定する（Finder と同じ）。何も入力していなければ取り消しになり、確定が 2 回届いても操作は 1 回だけ。入力先をエディタへ戻すのは、Return と Esc のときと、ほかをクリックしても入力先が入力欄に残っていたとき（行やタブのクリックは入力先を動かさない）。入力欄が入力先を失ったとき（パレットや検索欄へ移った、エディタをクリックした）は戻さない。戻すと、次に打った文字が開いている文書に入る（`aNameUsedBecauseTheFieldLostTheKeyboardLeavesTheKeyboardWhereItWent`）。
- 「ほかをクリックした」は、入力先の移動ではなく、ウィンドウのクリックそのものを見て知る（SwiftUI のビューをクリックしても入力先は動かず、入力欄には何も届かなかった。利用者の実機で、クリックしても入力欄が閉じなかった）。クリックは飲み込まない。確定は、クリックが相手に届いた後に行う。ウィンドウの閉じるボタンだけは除く（2026-12-28、レビューの指摘）。終了の確認より先に名前が確定し、名前の変更がそれだけで尋ねて保存するので、終了をやめても戻らない（`theCloseButtonOfTheWindowDoesNotUseTheName`）。入力欄が入力先を失ったときに確定するかは、失った時点で決める（`TreeEdit.fieldLostKeyboard`）。後で決めると、確認のために別のプロジェクトを表示したことで失った分が、確認が終わってから確定する。タブの ✕ は除かない。確定するのはボタンを押したとき、閉じるのは離したときで、名前の変更の確認は、閉じる操作が始まる前に終わる（推論。実機では未確認）。
- 入力欄からの確定の要求は、その欄が出していた名前の分だけに効く。遅れて届いた要求（欄が消えた後、クリックの後）が、その時点で入力中の別の名前を確定したり閉じたりしない（`aLateRequestOfAnEarlierFieldLeavesTheNameThatIsTypedNow`）。
- 「既定のアプリで開く」（2026-12-26。ファイルツリーとタブの右クリック。テストは `WorkspaceDefaultAppTests`）は、「保存して開く」を選んだときの保存（`Workspace.write`）のほかには、ディスクを変えない。ほかのアプリが読むのはディスク上の内容なので、未保存の編集があるときは、先に保存するかを尋ねる。キャンセルしたとき、尋ねる相手がいないとき、頼まれた保存ができなかったときは開かない（`nothingIsOpenedAfterACancelOrASaveThatWasNotMade`）。保存せずに開くと、編集はタブに残る（`withoutASaveTheEditsStayInTheTab`）。文書を手放さないので、`resolveUnsaved` は通さない。
  - リンクは、その先のファイルとして開く（ここで開くときと同じ。別のタブとして扱うと、リンク先のタブの未保存の編集を尋ねずに、古い内容を開く。`aLinkStandsForTheFileItLeadsTo`）。先がフォルダのリンクは、フォルダと同じく対象にしない（`aLinkToAFolderIsNotOpened`）。
  - どのタブのファイルかは、タブを開いたときのパスではなく、そのパスが今どこを指すかで決める。開いた後に、ファイルがリンクに変わったり、名前の大文字小文字が変わったりする（`aTabIsFoundByWhereItsPathLeadsNow`）。1 つのファイルに未保存のタブが 2 つあれば、両方を尋ねる。
  - 扱うのは、頼まれた時点でパスが指していた 1 つのファイルだけ。指す先は、保存が実際に書く先と同じ関数（`FileReplacer.target`）で求める。保存にもこのファイルを渡し、置き換える直前まで、ほかのファイルへは書かない（上の「シンボリックリンク」）。次の条件を、保存の直前、保存の途中の確認（上書き、UTF-8）の後、ブランチの切り替えを待った保存を行うとき、起動の直前の、どこでも同じに見る。1 つでも崩れていれば、その先は保存も起動もしない（2026-12-26、レビューの指摘。確かめる場所が離れていたときは、別のファイルに編集を書いて、頼まれたファイルを古い内容のまま開いた）。条件とファイルは 1 つの値（`Workspace.SavePurpose`）にして、待つ保存にも一緒に持たせる。ファイルだけを持たせていたときは、待つ間に頼まれたパスが別のファイルを指すようになっても保存した（2026-12-27、レビューの指摘）。
    - 頼まれたもの（タブ、ツリーのフォルダ）がまだある（`nothingIsOpenedForATabThatWentAwayWhileTheQuestionWasUp`、`nothingIsSavedForARequestThatIsGone`）。
    - 頼まれたパスが、今もそのファイルを指す（`nothingIsOpenedWhenThePathCameToLeadElsewhere`）。
    - 尋ねたタブがすべて開いていて、今もそのファイルを指す（`everyTabThatWasAskedAboutHasToBeThereInTheEnd`、`editsAreSavedOnlyToTheFileThatIsOpened`）。
  - 頼まれたパスがどのファイルを指すかを求められないとき（カーネルが拒むパス、見られないフォルダ）は、保存するかを尋ねずに、理由を知らせて終わる（`aPathThatLeadsNowhereForTheKernelIsReported`）。
  - 起動の直前の確認は、起動の呼び出しと同じ処理の中で行う。間にほかの処理が入らない。フォルダでないことと、尋ねていない未保存のタブが無いことも、ここで見る。
  - 開けなかった理由は、アプリが 1 回だけ知らせる。システムのダイアログは切ってある（`promptsUserIfNeeded`。Gatekeeper の確認は、切っても出る）。開くアプリが無いときのシステムの説明は「開けませんでした」だけなので、自前の文言にする（`DefaultApp`）。

### 見送る

- 複数選択、キー操作（Return で名前の変更、⌘⌫ でゴミ箱など。ツリーに選択の状態が無い）、操作の取り消し。
- ドラッグで見送ったもの: 移動の前の確認（未保存の編集があるときだけ出る）。閉じたフォルダの行（矢印以外）の上で待つと開く動き。ドラッグをやめたときに、途中で開いたフォルダを閉じ直す動き。Option を押しながらのコピー。Finder へのドラッグと、Finder からのドロップ。
- 名前の変更や移動で開き直したタブは、undo の履歴、カーソルとスクロールの位置、プレビューの表示状態を引き継がない（`Tab.location` を付け替える経路を足さないため）。開いていたフォルダは、名前を変えるか動かすと閉じた表示に戻る。
- ゴミ箱に入れる前の確認は出さない（Finder と同じ。戻せるため）。未保存の編集があるときだけ確認が出る。
- 表示中の差分が、名前を変えたか捨てたファイルのものでも、差分は閉じない。
- ゴミ箱への実際の移動（`FileManager.trashItem`）はテストしていない。テストは差し替えを使う（利用者のゴミ箱にテストのファイルを入れないため）。
- `RENAME_EXCL` に対応しないファイルシステムでは、存在を調べてから名前を変える（調べた後に作られた項目は上書きされうる）。
- タブを開いた後に、アプリの外で名前の大文字小文字だけが変わったファイルを、ツリーから名前の変更・移動・ゴミ箱に入れる操作（2026-12-26、レビューの対応中に再現した。以前からの動き）。タブは開いたときのパスで探すので（`Workspace.openTabs(at:)`）、未保存の確認が出ず、タブは古いパスのまま残る。編集はタブに残るので失われないが、保存すると古い名前のファイルができる。
- 「既定のアプリで開く」で見送ったもの:
  - スクリプト（`.command`）や、実行できるファイルを開く前の確認。既定のアプリがターミナルなので、開くと実行される（2026-12-26、既定のアプリを問い合わせて確かめた。実行はしていない）。Finder のダブルクリックと同じ。
  - ブランチの切り替え中に「保存して開く」を選んだとき、保存が済んでから開く動き。待つことになった保存は後で行い、ファイルは開かない。待っている間も書く先は頼まれたファイルだけで、上の条件が 1 つでも崩れていたら（タブのパスか、頼まれたパスが、別のファイルを指すようになったなど）書かず、編集はタブに残る（2026-12-26、レビューの指摘。`aSaveForAnotherAppThatWaitedIsMadeToNoOtherFile`、`aSaveThatWaitedIsNotMadeInAnotherFolder`）。条件が崩れた保存のためには、「今すぐ保存」も尋ねない（`aSaveForAnotherAppThatWaitedIsMadeWhileItIsWanted`）。同じタブのほかの保存も待っているときは、条件が崩れても、そちらは行う（`aSaveThatWaitedAlreadyIsMadeWhateverBecomesOfTheOtherApp`。上の「リポジトリを書き換える呼び出し」の、依頼 1 つずつの値）。その後に頼まれたふつうの保存は、今の指す先へ書く。確認の裏で切り替えが終わって保存が済んでいても、「今すぐ保存」を選んでも同じ（`aFileWhoseSaveWaitsIsNotOpenedInAnotherApp`、`aFileWhoseSaveWaitedIsNotOpenedThoughGitEndedBehindTheQuestion`）。
  - 開くアプリを選ぶ画面。フォルダとパッケージ（フォルダの形の書類）を開くこと。
  - 実際にほかのアプリを起動する部分（`NSWorkspace.open`）のテスト。テストは差し替えを使う。

## 設定ファイル（2026-12-12）

設定（外観、言語、フォントサイズ、インデントのガイド線の表示、行の blame、自動の fetch、git を使う前の確認、プレビューの 2 つ、Mermaid の場所、ショートカット）は、Application Support の `org.tamucode.TamuCode/settings.json` に JSON で保存する。アプリの外（手、スクリプト、コーディング用のエージェント）からも変えられるようにするため（利用者の要望）。ファイルの読み書きは `SettingsFile`（`TamuCore/Session`）の 1 か所。場所とキーは README の「設定ファイル」。

開いているフォルダの外にアプリがファイルを書く場所は、これと利用者のアイコンの保管庫（どちらも同じフォルダの中）、Caches の中の内蔵のアイコンのキャッシュの 3 つ。

### 持ち込む

- 読めないファイルは上書きしない。在るのに JSON のオブジェクトとして読めないファイル（書きかけ、別物）には書かず、アプリは今の設定を保つ。起動時に読めなければ既定の値で動き、やはり書かない。設定画面にその旨を出す（`aFileThatCannotBeReadIsNotWrittenOver`、`aFileThatCannotBeReadKeepsWhatIsSetAndIsNotWrittenOver`）。
- 書くときは、渡されたキーだけを変え、ほかのキー（アプリが知らないものも）を残す。原子的に書く（`aWriteChangesTheKeysItIsGivenAndKeepsTheRest`）。
- 読むだけでは書かない。ファイルから当てた値を、ファイルへ書き戻さない（`aChangeMadeToTheFileFromOutsideIsTakenInAndNotWrittenBack`）。
- ショートカット（`keyBindings`）は 1 つのキーで、まとめて書く。1 つを変える直前に、ほかのショートカットをファイルの今の内容から取り直す。外から変えた直後で、まだ取り込んでいないショートカットを、前に読んだ内容で書き戻さない（2026-12-13、レビューの指摘。`aChangedShortcutIsAddedToTheShortcutsTheFileHasNow`）。
- 1 つの設定の保存先は 1 つ。ファイルがあるとき、設定とショートカットは UserDefaults に書かない。UserDefaults に残るのは、システムの文字列の言語を決める `AppleLanguages`、それをアプリが書いたことを示す `pinnedLanguage`、セッション、git を許可したリポジトリ（`withAFileTheSettingsAreKeptInItAndNowhereElse`）。
- UserDefaults にあった設定とショートカットは、ファイルへ移す。キーごとに移し、ファイルに既にあるキーはファイルの値を残す（アプリが初めてファイルを使う前に、誰かがファイルを作っていても、前の設定を失わない）。ファイルを書けたときにだけ、UserDefaults の古いキーを消す。読めないファイルがある間は移さず、UserDefaults に残す（`theSettingsOfTheUserDefaultsMoveIntoTheFileOnce`、`aFileMadeBeforeTheFirstLaunchStillTakesInTheOldSettings`、`aFileThatCannotBeWrittenLeavesTheUserDefaultsAsTheyAre`）。
- 実行中の反映は、ファイルではなくフォルダを監視して行う。置き換えで保存されたファイルは別のファイルになるため（`theWatcherOfTheFolderTellsWhenTheFileIsReplaced`）。
- テストと、画面を出さない描画は、利用者の設定ファイルに触れない。`AppSettings` と `KeyBindingStore` は、ファイルを渡さなければ UserDefaults（テストでは `ScratchDefaults`）に保存する。本物の場所を渡すのは `AppDelegate` だけで、`AppContext` の引数に既定値を置かない。

### 決めたこと

- キーが無いか、値が知らないものなら、既定として扱う。フォントサイズの 8 未満と 40 超の数は、8 と 40 にする（`aValueThatIsNotASettingIsTheDefault`）。言語のキーが無ければ、システムの言語に従う。キーが消えたら、アプリが書いた `AppleLanguages` も消す。システム設定でアプリごとに選んだ言語も同じ場所にあるので、アプリが書いたものだけを消す（2026-12-30、レビューの指摘。`aLanguageThatIsChosenNoMoreIsLetGo`）。公開前の版が書いた `AppleLanguages` には、アプリが書いた印が無い。新しい版を一度も起動しないうちに言語のキーを消すと、その値は残る（利用者が選んだ言語と見分けられないので、消さない）。
- プレビューの 2 つの設定（スクリプト、外部通信）と、git を使う前の確認も、このファイルから緩められる。利用者のホームに書ける者は、以前も UserDefaults を書けば同じことができたので、守りの線は変わらない。外部通信を開くのは、値が JSON の `true` そのもののときだけ（`onlyAPlainTrueOpensThePreviewsToTheNetwork`）。
- 同じキーがいくつかのコマンドに付いているときは、利用者が割り当てたものが、既定のものに優先する（新しい版が足した既定のキーに、利用者のものが負けないように。`aKeyTheUserGaveToACommandStaysWithIt`。2026-12-30、レビューの指摘。それまでは、コマンドの一覧で先のものが優先した）。利用者が割り当てたもの同士では、一覧で先のもの。
- ショートカットは文字列で書く（`"cmd+shift+p"`）。コマンドでない名前、ショートカットとして使えない値は読み飛ばし、そのコマンドは既定のまま（`theShortcutsAreInTheFileAsText`、`aShortcutIsWrittenAndReadAsText`）。
- 最初の起動で、既定の値を書いたファイルを作る（何が書けるかを、ファイルを見て分かるようにするため。`aFirstLaunchWritesTheDefaultsSoThatTheKeysCanBeSeen`）。

### 見送る

- コメント付きの JSON、スキーマ、値の誤りを知らせる表示（誤った値は、黙って既定になる）。
- 利用者のアイコンの指定を、このファイルから行うこと（アイコンは保管庫の `index.json` にある）。
- 実行中に設定ファイルを消したときに、既定の値へ戻す処理（2026-12-13、レビューの指摘）。消しても、実行中の設定はそのまま残る（外部通信の許可と自動の fetch も）。次の起動で既定になる。読めるが書き込めないファイルへの保存の失敗は、利用者に伝えない。
- ショートカットの記録を、設定の別のタブやメインのウィンドウへ移ったときに止める処理（同じレビュー）。記録は、キーを押すか Esc で終わるまで続き、その間のキー入力は記録が受け取る。設定のウィンドウを閉じると止まる。
- フォルダごとの設定。

## 利用者のアイコン（2026-12-12）

設定で、ファイル名・拡張子・フォルダ名に利用者の画像を当てられる。アイコン一式をフォルダからまとめて読み込むこともできる。画像はアプリの保管庫（Application Support の `org.tamucode.TamuCode/Icons`）にコピーし、表示はコピーから行う。利用者には「選んだファイルは後から動かしても消してもよい」と伝えているので、保管庫の画像は唯一の写しになる。ディスクの操作は `IconStore`（`TamuCore/Icons`）の 1 か所、一式の解釈は `IconPackReader`、どの名前にどの画像を出すかは `IconIndex`。

利用者が選んだ画像とフォルダは `FileAccess` を通さずに読む（文書として開かないため）。

### 持ち込む

- 書くのも消すのも、保管庫の中だけ。保管する名前は中身のハッシュと種類（`<sha256>.svg`）で、利用者のファイル名や一式の中のパスを、保管庫のパスに使わない。索引から読む名前も、この形のものだけを使う（`onlyNamesTheStoreGaveAreReadBack`）。
- 索引は、画像を置いた後に、原子的に書く。途中で止まっても、前の索引が生きる。失敗した変更は何も変えない（`whatIsNotAnImageOrHasNoUsableNameIsRefusedAndChangesNothing`、`aNewSetReplacesTheOneBeforeAndLeavesTheUsersOwnChoices`）。
- 消すのは、変更の前の索引が名指ししていて、新しい索引がもう名指ししない画像だけ。索引を書いた後に消す。保管庫のフォルダは列挙せず、それ以外のファイルには触れない。保管する名前の形をしていても、索引が名指ししていなかったファイルは消さない（アプリをもう 1 つ起動していると、そちらが保管したばかりの画像が、こちらの索引には無い）。消すのは `unlink` で、フォルダは中身ごと消えない（2026-12-13、レビューの指摘。それまでは、フォルダを列挙して名指しの無いものを `removeItem` で消していた。`anImageNoLongerNamedIsDeletedAndOneStillNamedStays`、`onlyWhatTheIndexNamedIsSweptAndNeverAFolder`）。
- 索引ファイルが在るのに読めないとき（JSON でない、この版のものでない）は、表示は空にし、変更はすべて断る。上書きも掃除もしない。上書きして掃除すると、唯一の写しがすべて消える（`nothingIsChangedWhileTheIndexCannotBeRead`、`anIndexThatCannotBeReadCountsAsEmptyAndDeletesNothing`）。
- 読める索引に、アプリの分からないものが 1 つでも混じるとき（規則でない項目、画像の無い規則、アプリが書かないキー）も、変更はすべて断る。表示は、読めた分を出す。書き戻すと分からない部分が落ち、その部分が名指ししていた画像も掃除で消える（規則の配列に `null` が 1 つ入っただけで、すべての指定と画像が消えた）。判定は、読んだ索引を書き出した形が、ファイルの内容と同じかどうかで行う（同じレビュー。`nothingIsChangedWhileTheIndexHoldsWhatIsNotUnderstood`）。
- 保管庫に既にある画像は、中身が同じときだけ使い回す。同じ名前で中身の違うファイル（壊れた、途中で切れた）は、書き直す（選び直しても直らなかった。`aStoredImageThatIsNotWhatItsNameSaysIsWrittenAgain`）。失敗した変更は、その変更で保管した画像を戻す（`aChangeThatFailsTakesBackTheImagesItStored`）。
- 一式から取り込む画像は、選んだフォルダの中の通常ファイルだけ。パスでもリンクでも、フォルダの外へ出るものは取り込まない。種類は svg と png、1 個 1 MB まで、全体で 5,000 個・64 MB まで。取り込まなかった数は利用者に伝える（`anIconThemeOfVSCodeIsReadAsASet`）。
- 画像は、元のファイルやフォルダが消えても表示できる（`theImageIsCopiedSoTheChosenFileCanGoAway`）。
- 読めない画像は、内蔵のアイコンに戻す。落とさない（`anImageThatCannotBeDrawnLeavesTheAppsOwnIcon`）。
- 画像は、文書の svg と同じく、別のプロセスで描く（2027-01-01、レビューの指摘。`SVGDrawer`）。アイコン一式は、ほかの人が作ったものを取り込める。細工された svg は、32×32 に描くだけでも 1.4 秒で 2 GB を使うか、CoreSVG の中で落ち、保管されるので起動のたびに繰り返す。PNG も分けない。437 KB の PNG が 60000×60000 画素になり、1 GB を超えた。`.png` という名前の svg も `NSImage` は描く（`anIconThatTakesTooMuchIsGivenUp`）。描いた画像はキャッシュに残し、次の起動では描かない。保管庫の画像が壊れているときは残さない。選び直して直った後も、壊れた絵が出続ける（`anImageThatWasDrawnIsReadFromTheCacheInTheNextLaunch`、`whatWasDrawnFromADamagedImageIsNotKept`）。壊れているかは、描くために読んだデータで見る。描いた後に読み直すと、描いている間に直ったものを見落とす（同じ日、再レビューの指摘）。
- 保管庫の場所は注入する。テストは一時フォルダを使い、利用者の Application Support には読みにも書きにも行かない。

### 決めたこと

- 名前の引き方は VS Code のアイコンテーマと同じ。名前全体、次にドットより後ろを長い順に拡張子として試す（`a.test.ts` は `test.ts`、`ts` の順）。大文字小文字は区別しない。各段で、個別の指定が一式より先。つまり、一式の長い一致（`test.ts`、`vite.config.ts`）は、個別の短い一致（`ts`）より先に出る（`theUsersOwnChoiceComesBeforeTheSetAtEachStep`）。
- 一式は 1 つだけ。読み込むと前の一式と入れ替わる。個別の指定は残る。
- 一式が「それ以外すべて」の画像（VS Code のテーマの `file`・`folder`・`folderExpanded`・`rootFolderExpanded`）を持つときは、それを使う。その一式を入れている間、内蔵のアイコンとフォルダの色分けは出ない。
- 索引の読み込みと画像の描画は、メインスレッドの外で行う。届くまでは内蔵のアイコン（索引）か空白（画像）を出す。画像は 32 ピクセル四方のビットマップにして持つ。

### 見送る

- VS Code のテーマのうち、言語 ID による指定（`languageIds`）、親フォルダ付きの名前（`.github/workflows`、`.config/x`）、ハイコントラスト用の指定、フォントの文字によるアイコン。
- 個別の指定の、ライト表示用の別画像。
- サンドボックスを有効にしたときの、選んだファイルへのアクセス権の扱い（`startAccessingSecurityScopedResource`）。今はサンドボックスの外なので要らない。
- 読めない索引からの復旧の操作。保管庫の `index.json` を利用者が直すか消すまで、変更はできない。
- アイコン一式の `package.json` が名指しするテーマの JSON を、選んだフォルダの中に限る確認（2026-12-13、レビューの指摘。推測として挙がった）。外の JSON は読まれうるが、テーマとして解釈されるだけで、画像は選んだフォルダの中の通常ファイルしか取り込まない。
- 保管庫のフォルダ（`Icons`、`images`）が別の場所へのリンクのときの扱い（2026-12-13、レビューの指摘）。利用者自身の Application Support の中で、リンクを置けるのは利用者だけ。リンクの先が保管庫になる（設定のフォルダごと別の場所へ置く使い方と区別できない）。
- 複数のプロセスからの同時の変更を直列化する仕組み（同じレビュー。設定ファイルも同じ）。読んでから書くまでの間（数ミリ秒）に別のプロセスが書くと、片方の変更が残らない。画像は、上の掃除の規則で、ほかのプロセスが保管した分を消さない。

## プロジェクトのタブ（2026-12-27）

1 つのウィンドウで、いくつものプロジェクト（フォルダ）を行き来する。プロジェクトごとに `Workspace` が 1 つあり、並びと、表に出ている 1 つは `Projects` が持つ。エディタとビューアの入れ物はウィンドウに 1 つずつで、`Projects` が渡す。確認役とセッションはアプリに 1 つずつで、`Windows` が持つ（下の「複数のウィンドウ」）。`Workspace` からほかのプロジェクトへは `WorkspaceHost` を通す。テストは `ProjectsTests`。

### 持ち込む

未保存の編集

- 別のプロジェクトに移っても、タブ、未保存の編集、取り消しの履歴、カーソルは残る（`goingAwayAndComingBackLosesNothing`）。
- エディタは 1 つを使い回すので、見せるものを替えたら、その場でエディタの中身も替える（`Workspace.handToEditor` → `EditorBridge.hold`。2026-12-28、レビューの指摘）。画面の更新を待つと、その前に届いたキーが、前のファイルを見えないまま書き換える。プロジェクトの切り替えだけでなく、ファイルのタブ、差分、プレビューへの切り替えも同じ。エディタの無いものを見せるときは、入力先を手放させる（`aKeyRightAfterGoingToAnotherProjectIsForThatProject`、`aKeyRightAfterGoingToAnotherTabIsForThatTab`）。その間もエディタは前の文書を持ち続けるので、選択範囲を検索語に使わない（`aSelectionThatIsOutOfSightIsNotSearchedFor`）。
- 終了の確認は、すべてのプロジェクトの分を先に尋ね、それから保存する。1 つでもキャンセルなら、どのファイルも書かない（`quittingAsksAboutAllBeforeItSavesAny`）。そのため、未保存の確認は「尋ねる」（`Workspace.askAboutUnsaved`）と「行う」（`settle`）に分けてある。1 つのプロジェクトの中で閉じるときは、続けて行う（`resolveUnsaved`）。
- 未保存を尋ねている間は、ファイルツリーに入力中の名前を使わない（`TreeEdit.isHeld`。2026-12-28、レビューの指摘）。プロジェクトを離れると名前は確定するが、開いているファイルの名前の変更は、それだけで未保存を尋ねて保存する。終了でも、閉じるときでも同じで、やめたら名前は入力中のまま残る（`aNameThatIsBeingTypedWaitsWhileQuittingAsks`、`aRenameThatIsBeingTypedWaitsWhileClosingAsks`）。プロジェクトを閉じるときは、ファイルをすべて閉じ終えてから名前を確定する。新しいファイルは作るだけで、タブは開かない（`aNameThatIsBeingTypedIsUsedWhenTheProjectIsClosed`）。閉じる時点で裏に回っていても確定する。裏で無視するのは、入力欄から遅れて届いた確定だけ（`aNameIsUsedThoughTheProjectIsClosedBehind`）。
- 確認の裏で、Finder などから別のプロジェクトやファイルが開かれることがある。表に出ているプロジェクトは必ず 1 つで、同じフォルダのプロジェクトは 2 つにならない（`whatIsOpenedBehindAQuestionOnTheWayLeavesOneInFront`）。閉じる確認の裏でそのプロジェクトに開かれたファイルは、一緒に閉じず、プロジェクトごと残す（`aFileThatIsOpenedBehindTheQuestionKeepsTheProject`、`aFileThatIsOpenedWhileANameIsTypedKeepsTheProject`）。（2026-12-28、レビューの指摘）
- 裏のプロジェクトについて尋ねるときは、先にそれを表に出し、該当のファイルを見せる（`Workspace.showForQuestion`。`closingAsksAboutTheEditsAndCanBeCancelled`、`aSaveThatWaitedBehindAsksInFront`）。
- 同じファイルを 2 つのプロジェクトで開いて両方で編集すると、後から保存するほうは競合になり、上書きの確認が出る（`aFileThatIsOpenInTwoProjectsIsNotWrittenOverUnasked`）。
- 裏のプロジェクトは、エディタの入力先・カーソル・本文に手を出さない（`Workspace.frontEditor`。`onlyTheProjectInFrontActsOnTheEditor`）。閉じた文書を手放させる `letGo` だけは、裏からも送る。

ブランチの切り替え（git はリポジトリ全体を切り替え、同じリポジトリのフォルダを 2 つのプロジェクトで開ける）

- 切り替える前に、ほかのプロジェクトにも、そのリポジトリの中の未保存の編集が無いかを見る。あれば切り替えず、どのプロジェクトかを知らせる（`unsavedEditsInAnotherProjectKeepTheBranch`、`unsavedEditsInAnotherRepositoryDoNotMatter`）。
- 切り替えの始まり・長引いた・終わりは、すべてのプロジェクトに伝える（`SwitchNews`、`Windows.tellAll`。別のウィンドウのものにも）。実行中の保存は、どのプロジェクトからでも待つ（`aSaveInAnotherProjectWaitsForTheSwitch`）。実行中に開いたプロジェクトにも伝える（`aProjectThatComesDuringTheSwitchWaitsToo`）。始めたプロジェクトが途中で閉じても、終わりは届く（`theEndIsHeardThoughTheProjectThatBeganItIsClosed`）。切り替えは、アプリ全体で 1 つずつ。
- 待っている保存の一覧、尋ねている最中か、「今すぐ」の答えは、切り替えに 1 つで、全プロジェクトが同じもの（`Workspace.BranchSwitch`）を見る（2026-12-28、レビューの指摘。プロジェクトごとに持っていたときは、終了で 2 つ目のプロジェクトの保存が頼まれないまま終わり、同じ切り替えについて 2 回尋ね、「今すぐ」が片方にしか効かなかった）。長引いたときの確認は 1 回で、答えは待っているすべての保存に効く（`aLongSwitchIsAskedAboutOnceForAllProjects`）。終了のときは、全プロジェクトの保存を待ちの一覧に入れてから、待つかどうかを尋ねる（`quittingDuringASwitchKeepsTheSavesOfAllProjects`、`gitCanEndWhileQuittingAsksWhetherToWait`、`aSaveThatIsDeclinedWhileQuittingIsNotTriedAgain`）。

裏のプロジェクト

- 既定では、裏のプロジェクトはディスクも git も追わない（利用者の決定）。監視を止め、自動の fetch もしない。戻ったときに、監視を付け直してから、開いている文書をすべてディスクと照らし、ツリー・git・変更マーカーを読み直す（`Workspace.catchUp`。`aProjectBehindRestsAndCatchesUp`、`aProjectBehindIsNotWatched`）。裏に回った後で届いた git の結果は、監視を付け直さない（`aReadThatEndsBehindStartsNothing`）。裏に回る前に届いていたファイルの通知も、戻るまで扱わない（`anEventThatIsStillWaitingIsLeftForLater`）。待ってから git に聞くもの（変更ファイルの一覧、変更マーカー）も、待っている間に裏に回ったら聞かない（`gitIsNotAskedForAProjectThatWasLeftMeanwhile`）。裏に回った後でブランチの切り替えが終わったときも、戻るまで読まない（`theEndOfASwitchReadsNothingBehind`）。待っていた保存が裏で行われたときも、変更マーカーと行の変更者は、戻ったときに読む（`aSaveThatIsMadeBehindAsksGitNothing`）。
- 設定 `backgroundProjects` を入れると、裏でも追い、変更ファイルの数をタブに出す。コミットグラフと、裏の文書の変更マーカーは読まない（`theUserCanHaveThemKeptUpToDate`）。変更の一覧を出したまま離れたプロジェクトに戻ったら、読み直す（`theListOfChangesIsReadAgainWhenItsProjectComesBack`。一覧はリポジトリ全体のもので、監視はフォルダの中だけなので、同じリポジトリの別のフォルダで変わったものは、裏では分からない。2026-12-30、レビューの指摘）。
- プレビューの許可（スクリプト、外部通信）が変わった知らせは、`AppSettings` に口が 1 つしか無いので、`Windows` が受けて、すべてのウィンドウのビューアに伝える（`theSettingsReachTheViewersOfAllWindows`）。プロジェクトが受けていると、それが閉じた後は誰にも届かず、前の許可のままプレビューが動き続ける（`thePreviewsAreToldOfTheirPermissionsWhateverWasClosed`）。
- 閉じたプロジェクトは、監視・fetch・検索を止めて手放す（`aClosedProjectIsGone`）。

セッション

- 起動で読むのは、最後に見ていたプロジェクトだけ。ほかはタブだけを出し、フォルダがあるかも調べない（ネットワークのディスクや、許可の確認のダイアログで、起動が待たされるため）。1 度も表示しなかったプロジェクトの内容は、読んだときのまま次のセッションへ渡す（`allProjectsComeBackAndOnlyTheOneInFrontIsRead`）。
- 読めないフォルダ（動かした、ディスクがつながっていない）のタブは、消さずに残す（`aFolderThatCannotBeReadKeepsItsTab`）。開いていたファイルの記録も残す。読めたかどうかは、復元そのものの結果で決める（`Workspace.restore`）。先に確かめるだけだと、確かめた後に名前が変わったときと、フォルダの場所に別のファイルがあるときに、空のプロジェクトとして記録を上書きする（2026-12-28、レビューの指摘。`whatWasOpenIsNotForgottenWhenTheFolderIsGone`）。一覧は読めても中のファイルへたどれないフォルダも、読めない扱いにする（`FilePath.canReadFolder`。`whatWasOpenIsNotForgottenWhenTheFolderCannotBeEntered`）。フォルダの場所がリンクになっていても、その先で開き直す（`whatWasOpenComesBackThroughALink`）。
- Finder から渡されたファイルが、まだ表示していないプロジェクトの記録にあれば、そのプロジェクトで開く（`aFileIsFoundInAProjectThatWasNotShownYet`）。記録の後でファイルがリンクに変わっていることがあるので、記録したパスが今どこへ導くかで比べる（2026-12-28、レビューの指摘。渡されたパスの書き方を照合に足していくと、リンクの組み合わせごとに漏れた。`aRecordedFileThatBecameALinkIsFound`）。ディスクを調べるのは、ほかで見つからなかったときの、プロジェクトのフォルダの外のファイルだけ。フォルダは、応答しないディスクにあることがある。フォルダの中のファイルは、フォルダの場所と、渡されたパスそのもので見分ける（`aRecordedFileThatLeadsOutOfItsFolderIsFound`）。
- 保存先は UserDefaults の `projects` の 1 つ。前の形（`session`、フォルダ 1 つ分）は 1 度だけ引き継ぎ、最初の保存で消す（`theSessionFromBeforeThereWereSeveralIsTakenOver`）。読めないプロジェクトは飛ばし、ほかを戻す（`aProjectThatCannotBeReadIsLeftOut`）。

### 見送る

- ファイルツリーでの名前の変更・移動・ゴミ箱と、「既定のアプリで開く」で、ほかのプロジェクトで開いている同じファイルを追うこと。編集はそのタブに残り、「ディスク上で削除されました」と出る（失われない）。「既定のアプリで開く」は、ほかのプロジェクトの未保存の編集を尋ねずに、ディスク上の内容を開く。
- 数字のキー（⌘1〜⌘0、⌥⌘1〜⌥⌘0）を、設定で別のキーに変えること。コマンドに同じキーを付ければ、そちらが優先する（`theNumberKeysGoToTheTabAtThatPlace`）。
- 2 本指でのサイドバーの開閉（`SidebarSwipe`）を、HTML と Markdown のプレビュー、3D の上で効かせること。Web ビューはジェスチャを渡さず（画面外での試作で確認。2026-12-28）、3D は自分の操作に使う。横に長い行のあるエディタでは、左端に着いてからもう一度右へ動かすと開く。
- 2 本指を離した後に慣性のスクロールが来なかったとき、イベントのモニタをその場で外すこと（2026-12-28、レビューの指摘）。来るかどうかは、離した時点では分からない。残ったモニタは、次のスクロールのイベントが何であっても、何もせずに外れる。時間で外すと、待つ長さを誤ったときに、短く払う操作が効かなくなる。
- 閉じたプロジェクトを開き直したときに、前に開いていたファイルを戻すこと。最近開いたプロジェクトの一覧。
- プロジェクトの間で、ファイルのタブを移すこと。
- 裏のプロジェクトで外部の変更があったことの知らせ。
- 設定を入れていても、起動してから 1 度も表示していないプロジェクトは追わない。変更ファイルの数も出ない。
- 同じリポジトリの別々のフォルダを 2 つのプロジェクトで開いているとき、変更ファイルの数をそろえること（2026-12-28、レビューの指摘）。一方のフォルダの中だけの変更は、もう一方の監視には届かず、次に git を読むまで古い数が残る。フォルダを 1 つだけ開いていて、リポジトリの中のそのフォルダの外が変わったときと同じ。表示の数だけの違いで、何も失われない。
- 記録したフォルダが、後からほかのプロジェクトのフォルダへのリンクに変わったとき、同じフォルダのプロジェクトが 2 つになること。

## 複数のウィンドウ（2026-12-29）

プロジェクトを別のウィンドウに分けられる（利用者の要望）。タブを列の外へドラッグして離すか、タブの右クリック、または Finder の項目「TamuCodeの別ウィンドウで開く」で分かれる。ウィンドウごとに `Projects`・エディタ・ビューアの入れ物が 1 つずつあり、並びと、キー入力を受ける（最後に受けた）1 つは `Windows` が持つ。2 つ以上のウィンドウに関わることは `Windows` が決め、画面に出すのは `WindowStage` が行う。テストは `WindowsTests`。

### 持ち込む

- プロジェクトは、`Workspace` ごと移る。未保存の編集、取り消しの履歴、カーソルは残り、確認も出さない（`aProjectGoesToAWindowOfItsOwnWithAllThatIsOpenInIt`）。移る前に、元のウィンドウのエディタに本文を手放させる（`Workspace.leaveWindow`）。手放させないと、2 つのテキストビューが 1 つの本文を持つ。前にいたウィンドウへ戻っても、また表示できる（`aTextIsInTheEditorOfItsWindow`）。
- 同じフォルダは、アプリ全体で 1 つのウィンドウにしか開かない。開き直すと、開いているウィンドウを前に出す（`aFolderIsOpenInOneWindowOnly`）。Finder からのファイルは、どのウィンドウにあっても、そのプロジェクトで開く。
- ウィンドウを閉じると、その中のプロジェクトだけを尋ねる。すべて尋ねてから保存し、1 つでもキャンセルなら何も書かず、ウィンドウも残る（`closingAWindowAsksAboutItsProjectsOnly`）。確認の裏でそのウィンドウに開かれたものがあれば、閉じない（`aFileThatIsOpenedBehindTheQuestionKeepsTheWindow`）。ツリーで入力中だった名前の誤りを知らせている間に開かれたものも同じ。タブをすべて閉じてから名前を使い、その前後で開いているものを比べる（`aFileThatIsOpenedBehindTheReportAboutANameKeepsTheWindow`、`aFolderThatIsOpenedBehindTheReportAboutANameKeepsTheWindow`。2026-12-29、レビューの指摘）。既にあるフォルダやファイルを Finder から頼まれて見せた場合も、閉じない。開いているものが変わらないので、頼まれた回数を `Project.timesAskedFor` に数えて比べる（`aFolderOfTheWindowThatIsAskedForKeepsIt`。プロジェクトを 1 つ閉じるときも同じで、頼まれたファイルのタブは残り、ほかのタブは閉じる。閉じるのは、閉じると言った時点にあったタブだけで、最初の確認が出る前に控える（`Workspace.Closing`。表のプロジェクトを離れる途中の確認も含む。`aFileThatIsAskedForWhileAnotherProjectIsLeftKeepsItsTab`）。タブを 1 つ閉じるときも同じ（`aFileThatIsAskedForBehindItsOwnQuestionStays`）。`aFolderThatIsAskedForBehindTheQuestionKeepsItsProject`、`aFileThatIsAskedForBehindTheQuestionKeepsItsTab`）。
- 手放すタブは、すべての確認と保存が済んだ後に、もう一度見る。順番が来たときに尋ねることが無かったタブにも、後の確認の裏で、失うものができることがある。尋ねていないものが残っていれば、閉じず、終了もしない。破棄と答えた本文は、その版（`editVersion`）のままなら手放す（`Workspace.LeavingTab`。1 つのタブ、すべてのタブ、プロジェクト、ウィンドウ、終了のどれでも同じ。2026-12-29、レビューの指摘。消えたファイルの保存が切り替えを待っている間に、そのファイルが一度戻り、別のファイルの確認の裏でまた消えると、待っていた保存ごと本文が失われた。`aSaveThatWaitsIsNotDroppedBehindAQuestionAboutAnotherFile`）。止めたときは、理由になったタブを前に出す。待っていた保存が済まずに止まったときも同じ（`theTabWhoseSaveCameToNothingIsShown`。消えたファイルなら、タブの上に「ディスク上で削除されました」と出ている）。
- 保存を頼まれて、まだ書けていない本文は、ファイルが消えたら、編集が無くても未保存として扱う。本文がメモリにしか無いため。頼まれた保存の状態は、文書が 1 つだけ持つ（`DocumentFile.askedSave`：無し、まだ行える、ファイルが消えた）。保存を頼まれたときのほか、ディスクを見てファイルが無いとわかったどの場所でも「ファイルが消えた」に移り、`isDirty` に含まれる。閉じる前に尋ね、同じ場所に別の内容（ほかのブランチのファイル、フォルダ、バイナリ）が現れても置き換えず、上書きの確認を通し、別の文字コードで開き直すのも断り、ブランチの切り替えも止める。終わるのは、保存できるか、元と同じファイルが戻っているのを保存のときに確かめるか、利用者が再読み込みを選んだとき。「破棄」は閉じることへの答えなので、結局閉じなかったタブは、本文がまだ失われうるなら、次も尋ねる。
  - ファイルがある間に保存を頼まれ、待っている間に編集を取り消し、それからファイルが消えた場合も同じ。順序は問わず、git が終わる前でも後でも、別のファイルの確認の裏でも、2 度目に閉じるときも尋ねる（`aTextWhoseEditsWereTakenBackIsNotLostWithItsFile`、`aTextWhoseEditsWereTakenBackIsNotLostBehindAQuestion`）。待っていた保存がファイルを勝手に作らない規則は変えない。
  - 待っている間に、ファイルがテキストとして読めないもの（フォルダ、バイナリ）に置き換わったときも、本文を残して尋ねる。別のテキストに置き換わったときは、編集が無ければ、これまでどおりディスクに従う（`aTextThatWaitsIsNotReplacedWithWhatIsNoText`）。
  - 文字コードを選んで開き直そうとして、ファイルが無いか、テキストとして読めないとわかったときも、そこから未保存に数える（`reopeningATextThatWaitsNoticesThatItsFileIsGone`）。テキストとして読めるかは、文字コードの指定なしで決める。バイナリも、選んだ文字コードによっては文字列になるため。元と同じ内容のファイルと、指定なしでもテキストと読めるファイルは、選んだ文字コードで開き直す（`reopeningATextThatIsToBeSavedTakesNoBinaryForText`。2026-12-29、4 回目と 5 回目のレビューの指摘）。
  - 編集を取り消した後にもう一度保存を頼まれたか、閉じる操作が取りやめになって、書くものが無いとわかったときは、前からの依頼も含めて、保存はそこで終わる。後から打った内容は、頼まれていないので書かない（`whatIsTypedAfterASaveWithNothingToWriteIsNotSavedUnasked`）。ただし、git が動いている間はまだファイルが変わりうるので、本文を守る印だけを、git が終わるまで文書に残す（`DocumentFile.keepForSwitch`）。その間にファイルが消えるか、テキストでないものに替わったら、未保存に数える（`aTextThatWasSavedIsKeptWhileGitCanChangeTheFile`）。印は、閉じる操作の取りやめや「破棄」では消えない（`aClosingThatIsGivenUpDoesNotEndTheKeepingOfAText`）。印だけの文書のために「今すぐ保存」を尋ねない（`aLongSwitchIsNotAskedAboutForASaveWithNothingToWrite`）。閉じるときに失うものが無ければ、何も尋ねない（`closingATextThatWaitsWithoutEditsAsksNothing`）。切り替えの終わりで外すのはこの印だけで、「ファイルが消えた」という状態は、元どおり戻っていても、次に保存するまで残す（`aFileThatWentAndCameBackIsSavedByTheNextSave`）。終わりの知らせは全プロジェクトに届くので、まとめて解くと、関係の無いリポジトリの、保存できなかった本文まで守られなくなる（`theEndOfASwitchChangesNothingForAFileElsewhere`）。2026-12-30、レビューの指摘。印の代わりに依頼を待ちの一覧に残していた間は、後から打った内容まで保存した。
  - 元と同じ内容のファイルを、文字コードを選んで開き直したときは、依頼も印もそこで終わる。ディスクの内容を読み直すよう、利用者が後から選んだため（2026-12-29）。
  - 閉じる確認に「保存」と答えた後、ほかのファイルで取りやめたときは、その保存はそこで終わる。その時点でファイルがあれば、後は編集があるかどうかだけで決める。無ければ、消えたものとして扱う（`aSaveThatWasNotEvenTriedIsNotOpen`）。
  - 「削除されました」と出ている文書の保存では、その場所に何かがあるだけでは保存済みとしない。元の内容と同じかを確かめる（`aSaveOfAFileThatIsGoneIsNotTakenAsDoneByWhatIsInItsPlace`）。
  - 保存できた後、または本文がディスクの内容に置き換わった後に消えたファイルと、保存を頼んでいない、消えただけのファイルは、これまでどおり尋ねない（`whatWasSavedOrReplacedIsNotAskedAboutAgain`）。断られたか失敗した保存は、ファイルがあれば、そこで終わる。後は、編集があるかどうかだけで決める。
  - テストはほかに `aSaveThatFailedBehindAQuestionAboutAnotherFileKeepsItsTab`、`quittingAsksAboutASaveThatFailedInAnotherWindow`、`aTextThatCouldNotBeSavedIsNotTakenForWhatIsInItsPlace`、`aTextThatCouldNotBeSavedIsSavedWhenItsFileIsBack`、`aTextThatCouldNotBeSavedIsAskedAboutAgainWhenItStays`、`aSaveThatWaitedAsksWhenTheOtherBranchHasTheFile`、`aSaveThatFailedKeepsATextWithoutEdits`。2026-12-29、3 回のレビューの指摘。閉じるときにだけ見る印、次に、頼まれた時点でファイルが無いときだけ立つ印にしていた間は、順序を変えるたびに、気づかないまま失われる経路が残った。順序の漏れは、4 通りの始まり方のそれぞれから、起こりうることを 3 手まで総当たりにするテストで防ぐ（`aTextThatIsToBeSavedIsNotLostInAnyOrder`）。
- ブランチの切り替えの知らせは、しまってある最初のウィンドウにも届ける。切り替えの間に新しく作るウィンドウには、それまでの知らせを引き継ぐ。届いていないと、切り替え中の保存が待たずに書かれるか、終わった後も待ち続ける（`aSaveInAWindowThatComesDuringTheSwitchWaits`。新しいウィンドウ、使い回し、「ウィンドウ」メニューからの呼び戻し、終わった後の使い回しの 4 通り。2026-12-29、レビューの指摘）。
- プロジェクトを離れる途中の確認の裏で、そのプロジェクトが別のウィンドウへ移ったら、離れる処理を続けない。続けると、移った先で表にあるのに裏の扱いになる（`aProjectThatMovesBehindTheQuestionOnTheWayIsInFrontInItsWindow`）。
- 移ったプロジェクトの本文とビューアを、元のウィンドウに作り直さない。SwiftUI は、取り去るビューを、前のタブのままもう一度更新することがある。エディタとビューアのビューは、そのウィンドウの今のタブかどうかを確かめてから表示する（`WindowContext.shows`、`theEditorDoesNotTakeBackATextThatHasLeft`。2 つ続けて分けると、1 つの本文が 2 つのエディタに付いた）。
- 終了の確認は、すべてのウィンドウの分を先に尋ね、それから保存する（`quittingAsksAboutAllWindowsBeforeItSavesAny`）。別のウィンドウのファイルについて尋ねるときは、そのウィンドウを前に出す。最後のウィンドウを閉じるのは、これまでどおり終了。
- セッションには、移動の途中の状態を書かない。書くと、プロジェクトがどのウィンドウにも無いか、両方にある記録が残る（`theSessionNeverLosesAProjectOnItsWay`）。最初のウィンドウの記録の一部が読めなくても、その中にあるほかのウィンドウの記録は読む（`theOtherWindowsAreKeptWithTheFirst`）。コマンドラインで渡したフォルダが別のウィンドウにあるときも、最初のウィンドウは前に見せていたものを見せる（`theFirstWindowKeepsWhatItShowed`）。保存先は今までと同じ `projects` の 1 つで、最後に使ったウィンドウの記録の `others` に、ほかのウィンドウを使った順に入れる。ウィンドウを 1 つしか知らない版で開くと、最後に使ったウィンドウだけが戻り、次の保存でほかは消える。
- 未保存の編集があるとブランチを切り替えない決まりは、別のウィンドウのプロジェクトにも当てる（`unsavedEditsInAnotherWindowKeepTheBranch`）。
- プロジェクトを移した先のウィンドウは、移した後にもう一度、まだ開いていてそのプロジェクトを持っているかを確かめてから、今のウィンドウにして前に出す。移した先でプロジェクトを見せるとき、そこで入力中だった名前の誤りの知らせなどが出ることがあり、その裏でウィンドウが閉じるか、プロジェクトがさらに別のウィンドウへ移ることがある。確かめないと、ウィンドウの一覧が空になるか、同じウィンドウが 2 つ記録され、セッションの保存か終了の確認でアプリが落ちて、未保存の編集を失う（`theWindowAProjectGoesToIsClosedOnTheWay`。2026-12-30、レビューの指摘。実行中のアプリでは起こしていない）。

### 決めたこと

実装の中で決めた暫定の仕様で、利用者の承認はまだ得ていない（2026-12-29）。

- 最初のウィンドウは、これまでどおり SwiftUI の `Window` シーン。2 つ目からは AppKit で作る。`WindowGroup` は使わない（`.claude/rules/app.md` の「引き継いだ制約」）。最初のウィンドウをほかより先に閉じたときは、画面から外すだけにして、次に要るときに使い回す（`theFirstWindowComesBackWhenAnotherIsNeeded`）。使い回したときも並びの先頭に戻す。
- 全画面から出るのにシステムが失敗したら、全画面の表示に戻す。しまう途中だったウィンドウは、空のまま、ほかと同じウィンドウとして残る（`aWindowThatStaysInFullScreenIsStillOneOfThem`。テストが確かめるのは、失敗の知らせを受けた後の状態だけ。失敗は実機では起こしていない）。
- 1 つだけのプロジェクトは、タブをドラッグして分けられない（分ける意味がなく、名前をつかむとウィンドウが動く）。そのまま、ほかのウィンドウのタイトルバーにポインタを載せて離すと、そのウィンドウに入る（2026-12-30、利用者の要望。`WindowJoin`、`aWindowWithOneProjectJoinsTheOneItIsDroppedOn`）。載せている間はウィンドウが透ける。つかんだ時点で、後ろに別のウィンドウのタイトルバーが重なっていたら、そのウィンドウには、一度そこを離れるまで入らない（クリックや、少し動かしただけで入らないように。重なっていないウィンドウには、まっすぐ移っても入る）。名前以外の空いている所をつかんだときは、動くだけで入らない。名前の行の左右の空きも同じ（2026-12-30、レビューの指摘。それまでは行のどこをつかんでも入った）。名前には、その左右 24 pt（閉じるボタンの場所）までを含む。
- プロジェクトのタブと名前は、手前でないウィンドウでも、最初のクリックから受ける（`allowsWindowActivationEvents`）。受けないと、そのクリックから始まるドラッグをシステムが引き取り、タブでなくウィンドウが動く。このため、手前でないウィンドウのタブを押すと、ウィンドウが前に出るのと同時に、そのプロジェクトに切り替わる。閉じるボタンだけは、最初のクリックでは閉じず、ウィンドウが前に出る（2026-12-30、利用者の決定。そのため、手前でないウィンドウで閉じるボタンから始めたドラッグは、タブでなくウィンドウを動かす）。
- 起動では、すべてのウィンドウが戻る。それぞれの表に出ているプロジェクトを読む。位置と大きさも戻る。最後に使っていたウィンドウが手前に出て、ほかは使った順にその後ろに重なる（2026-12-30、利用者の決定。`theWindowThatWasUsedLastComesBackInFront`）。閉じるボタンで先に閉じたウィンドウは、閉じたものとして戻さない（同じ決定）。
  - 手前に出すのは、並べ替えではなく、最後に使ったウィンドウの中身をシーンのウィンドウに入れる方法による。シーンのウィンドウは、システムが起動の途中で手前に出すため。システムが覚えた位置は、入れ替わる前のウィンドウのものなので、記録した位置を、画面に出る前（ビューがウィンドウに入った時点）に入れる（`theWindowOfTheSceneIsWhereItsProjectsWere`）。小さな試作で、この時点に入れた位置が、起動が終わっても残ることを確かめた（macOS 27.3、1 回）。
  - 使ったウィンドウが替わるたびにセッションを書く。終了を通らずにアプリが終わっても、同じ所に戻る。終了の確認が別のウィンドウを前に出しても、戻るのは利用者がいたウィンドウ（`quittingComesBackToTheWindowTheUserWasIn`）。確認の裏でそのプロジェクトが別のウィンドウへ移ったら、残ったものを見せる（`quittingComesBackToAWindowWhoseProjectWentAway`）。起動の途中に書く記録も、前回の位置と順番を保つ（`theLaunchKeepsWhatTheSessionSays`）。
  - 全画面にしたウィンドウは、全画面にする直前の位置で戻る。
- 全画面のウィンドウから分けると、新しいウィンドウも全画面になり、別の操作スペースに出る。macOS がそうする（アプリ上で確認）。アプリからは変えない。
- 保存先を分けた確認用のビルドで、アプリ上で確かめたこと（2026-12-29）：タブを引き出して分ける、別のウィンドウのタイトルバーへ落とす、分けたウィンドウを残して最初のウィンドウを閉じる、次に分けるとそれが使い回される、起動し直すとウィンドウが戻る、起動後の「開く」が今のウィンドウに入り、しまった最初のウィンドウは出てこない。全画面のボタンとガラス、その間のタブのクリックとドラッグ。マウスの操作はアプリに送ったイベントで、ボタンの帯はシステムの内部の口で出した。未確認：実際のポインタでの同じ操作、メニューバーを自動で隠す設定での全画面、Finder の項目から開くこと。
  - 実際のポインタでは、タブのドラッグでウィンドウが動いた（2026-12-30、利用者の報告）。タイトルバーのドラッグは、システムがアプリに渡す前に扱うので、アプリに送ったイベントでは分からない。直した後は、システムに渡す範囲をテストで確かめている（`aDragOfAProjectsTabIsNotOneOfTheWindow`）。

### 見送る

- ほかのウィンドウへ落とすときに、タブの間の場所を選ぶこと。いつも右端に入る。
- 全画面だったウィンドウを、次の起動でも全画面で戻すこと。
- 全画面に入る途中と出る途中にセッションを書くと、ウィンドウの位置として画面いっぱいの大きさが残ること。次に書くときに直り、終了のときは必ず書くので、残るのは、その直後にアプリが落ちたときだけ（2026-12-30、レビューの指摘。通知をまねたテストで確かめた）。
- ウィンドウを動かすか大きさを変えただけでは、セッションを書かないこと。次に書く前にアプリが落ちると、前の位置に戻る（同じレビュー）。
- 終了の確認が別のウィンドウを前に出している間にアプリが落ちると、次の起動でそのウィンドウが手前になること（同じレビュー）。
- 1 つだけのウィンドウを別のウィンドウに入れるとき、離したことと、そのときのポインタの位置を、1/60 秒ごとに尋ねて知ること。離した直後にタイトルバーの境目を越えると、離した場所と違う判定になりうる（同じレビュー）。
- 同じドラッグの間に、動かしているウィンドウより手前に別のウィンドウが出ると、見えていないタイトルバーを相手にしうること（同じレビューの推測。起こしていない）。
- 同じく離した後、移した先で確認や知らせが出ると、答えるまで元のウィンドウが透けたままになること。先に戻すと、画面から消える前に一瞬濃く出る恐れがある（同じレビュー）。
- 同じフォルダのプロジェクトが 2 つになった場合の統合。前回から開いていて、まだ表示していないプロジェクトのフォルダが、別のプロジェクトのフォルダへのリンクに置き換わると起こる。起動の前でも後でも起こり、その状態はセッションにも書かれる（プロジェクトのタブだけの頃から同じ）。内容は気づかないまま失われない: 同じファイルを両方で編集して保存すると、後の保存は上書きの確認を通り、断れば編集が残る（2026-12-29 に、テストの中で 1 回確かめた。レビューの指摘）。片方に寄せると、もう片方だけにあるファイルの記録と、未保存の編集の扱いを決める必要がある。
- Finder から渡されたファイルのタブを持つプロジェクトのフォルダが読めないとき、読めないと知らせた後、そのウィンドウで表に出ているプロジェクトにファイルを開くこと。渡されたファイルを開かないより良い（ウィンドウが 1 つの頃から同じ。同じレビュー）。知らせの裏で別のウィンドウが前に出ても、開くウィンドウは変えない（`aFileOfAProjectThatCannotBeReadOpensInItsWindow`）。確認の裏でプロジェクトが別のウィンドウへ移ったときは、移った先で開く（`aFileFollowsItsProjectToAnotherWindow`）。
- セッションの記録全体が壊れて読めないとき、上書きせずに残すこと。一部だけ読めない場合は、上のとおり、ほかを戻す。全体が読めないのは、JSON として壊れているときだけで、アプリは一度にまとめて書く。起動の直後の保存だけを止めても、次の操作か終了で上書きされるので、残すには別の場所への退避が要る。失われるのは、何を開いていたかだけで、ファイルの内容は失われない。
- 閉じる操作を最後の見直しで止めたとき、その理由を文で知らせること。理由になったタブを前に出すだけにする。
- 全画面で帯が出ている間の、タブの上にポインタを置いたときの表示。クリック、ドラッグ、スクロールは下のウィンドウに渡す（`clicksInTheStripReachTheWindowBelow`、`theRowIsScrolledThroughTheStrip`）が、ポインタの移動は渡していない。閉じるのは右クリックとショートカットでできる。

## 内蔵のアイコンのキャッシュ（2026-12-26）

内蔵のアイコンを描いた画像を、`~/Library/Caches/org.tamucode.TamuCode/BuiltInIcons` に残し、次の起動ではそれを読む。SF Symbols は、描くと図形のデータがアプリの終了までメモリに残るため（値は `docs/measurements.md`）。ディスクの操作は `IconCache`（`TamuCore/Icons`）の 1 か所、何を残すかは `BuiltInIconImages`。

### 持ち込む

- 置くのは、消えても描き直せるものだけ。利用者のアイコンは、描いた画像だけを置く（2027-01-01。名前は、中身のハッシュから作った保管庫での名前。元の画像は保管庫にある）。読めない、書けない、消えたのどれでも、描き直して続け、利用者には何も知らせない（`aFileThatIsCutShortOrGoneIsDrawnAndWrittenAgain`、`aFolderThatCannotBeWrittenOnlyMeansDrawingAgain`）。
- 別の版が描いた画像を出さない。アプリの実行ファイル（大きさと更新日時）、macOS の版、言語の組ごとにフォルダを分ける。アプリの版の番号は使わない（作り直しても変わらない）。実行ファイルを調べられなければ、キャッシュを使わない（`theStampFollowsTheAppTheSystemAndTheLanguage`、`iconsOfAnotherStampAreNotUsedAndGoAway`）。
- 見た目の違うアイコンが、同じファイルを使わない。名前は、種類・色・画面の倍率から作る（`everyIconColorAndScaleHasAFileOfItsOwn`）。
- 書くのは原子的に。読むときは大きさを確かめ、合わなければ使わない（中身の照合はしない）。
- 消すのは、新しい組のフォルダを作ったときの、ほかの組の分だけ。画像の名前の形（ハッシュに `.tamuicon` を付けたもの）の通常ファイルを消し、空になったフォルダを消す。ほかのものが入っているフォルダ、リンク、名前の形が違うものは残す（`iconsOfAnotherStampAreNotUsedAndGoAway`、`whatIsNoIconStaysInAFolderThatIsTakenAway`）。ハッシュだけの名前は、ほかのアプリも付ける（2026-12-26、レビューの指摘）。
- 掃除はリンクをたどらない。`BuiltInIcons` 自体がリンクなら、掃除しない。パスで消すと、リンクの先にある、名前の形が同じほかのファイルが消えた（同じレビュー。`nothingIsTakenAwayThroughALinkInThePlaceOfTheCache`）。開いたフォルダの記述子を基準に消す（`openat`、`unlinkat`）。確かめた後にフォルダがリンクに差し替わっても、リンクの先には届かない（コードからの推論。差し替えを起こすテストは無い）。
- 場所は注入する。本物の場所を渡すのは `AppDelegate` だけで、`AppContext` の引数に既定値を置かない。テストは一時フォルダを使う。

### 決めたこと

- 読むのはメインスレッドで、行がそのアイコンを初めて出すとき。1 つ 4 KB で、描くより速い。遅らせると、アイコンが後から現れる。書くのはメインスレッドの外。
- 大きさの上限は設けない。内蔵のアイコンは、種類が表で決まっていて、全部で約 300（1 つ 4 KB、画面の倍率と色ごと）。利用者のアイコンは、表示したものだけで、一式の上限の 5,000 個でも約 20 MB。取り除いたアイコンの画像は、アプリか macOS の版が変わるまで残る。

### 見送る

- 大きさは合っていて中身だけが壊れたファイルの検出。アプリか macOS の版が変わるまで、壊れた絵が出る。
- 版の違うアプリを交互に起動したとき、互いのキャッシュを消し合うこと。描き直すだけで済む。
- `.tamuicon` を付ける前の版が作ったフォルダの掃除。アプリが作ったと見分けられないので残る（公開前の版だけ）。

## ビューア

ビューアはファイルを書き換えないので、データが消える・壊れる規則はここにはない。ここにあるのは、前の実装から持ち込んだものではなく、作り直しの中で決めた規則。計測で決めた寿命の規則、開く経路の規則、プレビューを本文から作る規則、Web プレビューが読めるものとしてよいことの規則（計画で決めた既定の静的表示を守るためのもの）。

### 持ち込む

- ビューアは、タブが初めて表示したときに作り、タブが表示をやめるまで保持する。タブの切り替えでは破棄しない（破棄と作り直しを繰り返すと、pdf でメモリが積み上がった。計測は `docs/measurements.md`）。寿命を決めるのは `ViewerController` だけ（テストは `switchingTabsKeepsTheViewerOfEach`、`aTabThatStopsShowingItsViewerLosesIt`）。例外は 1 つで、プレビューの設定が変わったとき、画面に出ていない Web プレビューは捨てる（下の「html と markdown のプレビュー」）。
- タブがなくなる経路は 1 つ（`Workspace.remove`）で、そこからビューアに知らせる（`ViewerBridge`。テストは `viewersAreToldWhenTheirTabGoesAwayAndNotBefore`）。
- 表示専用のファイル（pdf、画像、xlsx と docx、3D）は、文書として読まない（`Document` を作らない）。ビューアは `DocumentLocation` を受け取る。
- 表示専用のファイル（3D を除く）は、ディスク上の変更に追従する（2026-12-26。「既定のアプリで開く」で編集して戻ったときに、前の内容が出たままになるため。利用者は、負荷がほぼ増えないなら追従させると決めた。計測は `docs/measurements.md`）。
  - 変わったかどうかは、テキストと同じ機会（監視の知らせ、アプリが前面に来たとき）に、ファイルの情報だけで見る（`Tab.checkFile`。中身は読まない。`aFileThatIsOnlyShownIsLookedAtLikeAText`、`aShownFileOutsideTheFolderIsWatchedOnItsOwn`）。
  - 読み直すのは、タブを表示しているときだけ。裏のタブは、次に表示するときに 1 回だけ読む（`aFileThatChangedOnDiskIsReadAgainWhenItsTabIsShown`。監視から画面のビューまでの全体は `aFileSavedByAnotherAppReachesTheView`）。
  - 読めない内容（書きかけなど）と、一時的に消えたファイルでは、出ている内容を残す（`aPDFThatIsReadAgainStaysAtItsPage`、`aTabCountsTheTimesItsFileChanged`）。ただし xlsx と docx は Quick Look に任せているので、読めない内容のときに何が出るかは確かめていない。
  - 変わったかどうかは、ビューアが読む直前と直後にそこにあった版と比べる（2026-12-26、レビューの指摘。`Tab.fileWasRead`）。前に見た版と比べると、読んだときだけファイルが無いか、同じ名前の別のファイル（書きかけなど）があって、その後に前のファイルが同じ日時と inode のまま戻ったとき、変わっていないことになり、「読めない」の表示や前の内容が残り続けた。直前と直後で違えば、読んでいないものとして扱う。読めなかった版は、変わるまで読み直さない（`aFileThatWasAwayWhenItWasReadIsReadOnceItIsBack`）。
    - 見送る: 読んでいる間だけ別のファイルに替わり、読み終える前に、前のファイルが同じ日時と inode のまま戻ったときは、気づかない（画像、pdf、xlsx と docx のどれも。レビューで、画像で再現された）。別のファイルの内容が、次にファイルが変わるまで表示に残る。ビューアにはパスを渡していて、実際に開かれたファイルが何だったかは、アプリからは分からない。表示だけの問題で、ファイルの中身は変わらない。画像だけは、自分で開いて読んだデータを渡せば防げるが、pdf ではファイル全体をメモリに置く形になり（推論。測っていない）、Quick Look に渡せるのはパスだけ。xlsx と docx は、Quick Look が後から読むので、この間が長い。
  - pdf はページと拡大率を保つ。xlsx と docx は先頭に戻る（Quick Look に、表示していた位置へ戻す手段が無い）。
- プレビューは、エディタと同じ `Document` の本文から作る（ファイルを読み直さない）。エディタ・プレビュー・左右分割は同じ文書を見せるだけで、切り替えで編集は失われない（`previewCommandsSwitchWhatATextFileShows`）。
- プレビューを作り直す合図は、入力による変更と、ディスクからの入れ替えの両方で出す（`Document.onTextChanged`）。入れ替えは編集の通知を通らないので、編集だけに掛けると、再読み込みの後に古いプレビューが残る（`thePreviewFollowsAReloadFromDisk`）。この合図はプレビュー専用で、エディタが別の文書を出すときに外す通知（`EditorController.show` が外す `onTokensChanged` など）には相乗りしない（`thePreviewKeepsFollowingWhenTheEditorShowsAnotherDocument`）。
- プレビューの結果は、作り始めた後に本文が変わっていたら捨てる（`aPreviewOfAnOlderTextIsDropped`）。作った結果は、表示中の内容と比べずに差し替える。文字列の `==` は正準等価なので、`é` を `e` と結合アクセントに書き換えた編集が「同じ内容」になり、プレビューが追従しなかった（2026-12-13、レビューの指摘。`thePreviewFollowsAnEditThatOnlyChangesTheFormOfACharacter`）。作り直すのは入力が止まってからで、タブがプレビューを表示していない間は何も作らない（`thePreviewFollowsTypingOnceItHasPaused`、`nothingIsMadeUntilTheTabShowsThePreview`）。
- テキストとして読めなかったファイル（バイナリ、大きすぎる）は、プレビューに切り替えられない（空の本文から空のプレビューを作らない。`aFileThatIsNotTextHasNoPreview`）。
- csv の表は行と列に上限（2 万行、200 列）を付け、切り詰めたらそのことを表示する（黙って欠けさせない。`rowsBeyondTheLimitAreLeftOutAndSaidSo`、`aTableThatWasCutSaysSoInTheUsersLanguage`）。
- svg だけは、最初からエディタと画像を左右に並べて開く（2027-01-01、利用者の要望。`ViewerKind.opensBesideText`、`anSVGOpensWithItsPictureBesideTheText`）。html・markdown は、開くたびに Web ビューを作ることになるので、含めない。
- svg は、別のプロセスで描く（2027-01-01、レビューの指摘。利用者が選択。`SVGDrawer`）。描く時間とメモリは、ファイルを作った人が決められる。`use` を 10 個ずつ 9 段に入れ子にした 2.4 KB のファイルは、12 秒で 17 GB を使い、終わらなかった。アプリの中で描くと、開いただけで固まり、ほかのタブの未保存の編集ごと強制終了になる。互いに参照し合う要素では、CoreSVG の中で落ちた。別のスレッドに移しても、どちらも防げない。
  - 描くのは同じ実行ファイルで、最初の引数が `--draw-svg` のときだけ、アプリにならずに 1 枚を描いて終わる（`Launch`）。標準入力から svg を読み、標準出力に PNG を書く。外部の参照は読みに行かない。ただし、macOS が後から取得できる未導入のフォントを svg が指定していると、システムがその取得を始めることがある（1 回、34 秒待った。前の描き方でも同じ部品を使っていた）。
  - 描くプロセスは、待ち時間を含めて 20 秒か、メモリ 1 GB を超えたところで、自分で終わる。メモリは 10 ms ごとに見るので、一時的には超えうる。アプリの側に、見張りや後始末の状態を持たせない（`anSVGThatTakesTooMuchIsGivenUp`、`whatCannotBeDrawnComesBackAsNothing`）。上限を超えたものと、svg として読めないものは、画像が変わらないだけで、理由は出さない。
  - タブごとに 1 枚ずつ描く。描いている間に来たものは、最後の 1 つだけを描く。描けたものは、次が待っていても出す。最後に描けた本文が残るのは、アプリの中で描いていたときと同じで、捨てると、描くのに時間が掛かる svg では、入力を続ける間、画像が変わらない（`ofTheTextsThatComeWhileOneIsDrawnOnlyTheLastIsDrawn`）。
  - アプリ全体で同時に描くのは 6 枚まで。ほかの処理が使うスレッドはふさがない（`onlyAFewAreDrawnAtATime`）。閉じたタブの描画は、途中で止めない。
  - 利用者が登録したアイコンも、同じ方法で描く（「利用者のアイコン」）。アプリの中で `NSImage` に渡してよい svg は、内蔵のロゴだけ。
- 画像のファイル（png、jpg、gif、webp、heic）は、2^28 画素（約 2.7 億。16384×16384）を超えたら「読み込めません」と出し、表示中に置き換わったときは今の画像を残す（2027-01-01、レビューの指摘。`anImageWithTooManyPixelsIsRefusedBeforeItIsDrawn`）。437 KB の PNG が 60000×60000 画素になり、表示すると 0.24 秒で 3 GB を超えた。ほかのタブの未保存の編集ごと強制終了になりうる。
  - 読んだ `NSImage` 自身に画素数を尋ねる。画素が展開されるのは描くときで、読んだ時点では数 MB しか使わない。先に別に調べる方法は採らない。調べた後に置き換わったファイルを展開しうるうえ、データから作った画像は、名前が `@2x` のものが倍の大きさで出る。
  - 動く PNG は、全コマの合計が同じ上限を超えたら、最初のコマだけを出す（`anAnimatedPNGWithTooManyPixelsInAllIsShownWithoutMoving`）。`NSImageView` は、PNG だけは、出したコマを展開したまま持ち続ける。471 KB で 8000×8000 の 60 コマのファイルが、8 秒以内に 3 GB を超えた。gif・webp・heic は溜まらないので、止めない。
  - 上限ちょうどの画像は、表示に約 1.1 GB（1 色 16 ビットなら約 2.2 GB、動く PNG から取った 1 コマなら、その 2 倍まで）を使う。断る理由（大きすぎる）や、動かない理由は、表示では区別しない。
  - 見送る: 1 色 32 ビットの TIFF に、上の種類の拡張子を付けたファイル。上限以内でも約 4.3 GB になる（計算。3 GB を超えるところまで確認）。拡張子を偽ったものだけで、量はそこで止まる。
- テキストとして読めなくなったファイル（ディスク上でバイナリに変わったなど）は、プレビューも出さない。前の画像や表が残っていた（2027-01-01、レビューの指摘。`Tab.showsViewer`、`anSVGOpensWithItsPictureBesideTheText`）。
- svg は WebKit ではなく `NSImage` で描く。スクリプトは動かず、外部の参照も読みに行かない（試作で確認。`docs/measurements.md`）。

html と markdown のプレビュー（Web ビュー）

- プレビューは `file:` の URL を読み込まない。文書は独自のスキーム（`tamu-preview:`）の住所を持ち、そのスキームの要求にはアプリが答える。文書そのものはエディタの本文で答え、関連ファイルは `DocumentLocation.mayRead` が許したものだけを読む（`PreviewAddress`）。判定は実パスで行い、`..` と、フォルダの外を指すシンボリックリンクを拒む（`nothingOutsideTheOpenedFolderMayBeRead`）。
- 単独で開いたファイル（フォルダを開かずに、Finder などから開いたファイル）は、そのファイルがあるフォルダの中を読める。上の階層は読めない（2026-12-10、利用者が選択。それまでは自分自身しか読めず、隣の css と画像が表示されなかった）。ディスクのルートとホームフォルダにじかに置かれたファイルは例外で、自分自身しか読めない（その下にあるものが多すぎる）（`fileOpenedOnItsOwnMayReadTheFolderItIsIn`、`foldersThatHoldTooMuchAreNotOpenedUp`、`aFileOpenedOnItsOwnMayReadTheFolderItIsInAndNothingAbove`、`aPageOpenedOnItsOwnShowsWithTheFilesNextToIt`）。
  - 承知の上の範囲: ダウンロードした html を単独で開くと、同じフォルダ（たとえばダウンロードフォルダ）の中身がそのページから読める状態になる。既定の静的表示では、読んだ内容が外に出る経路はない。スクリプトや外部通信を許可した場合は、フォルダを開いたときと同じく、そのフォルダの中身がページの手の届く範囲になる。
  - サンドボックスを足すときは、単独で開いたファイルに付く許可はそのファイルだけなので、この範囲は許可がなければ読めない（欠けたまま表示する）。
- 既定は静的表示。スクリプトを実行せず、http・https・WebSocket の読み込みを規則で止める。規則をコンパイルできなかったときは、ページを読み込まない（通信できる状態で表示しない）。外部通信を許可して読み込んだページも、許可を戻したときに規則が無ければ、空のページに置き換える（残すと、通信できるページが出たままになる。2026-12-13、レビューの指摘。`aPageLoadedWithTheNetworkOpenGoesWhenItIsClosedAndTheRulesAreMissing`）。
- 設定（スクリプト、外部通信）が変わったら、画面に出ていない Web プレビューを捨てる（同じレビュー）。Web プレビューは、何をしてよいかを、表示するときに受け取る。ビューアはタブを切り替えても保持するので、画面に出ていないプレビュー（アクティブでないタブ、差分の裏）は、最後に表示したときの許可のまま動き続け、設定で止めたはずのスクリプトも、次に表示するまで止まらなかった。捨てたプレビューは、次に表示するときに今の許可で作り直す。画面に出ているプレビューには、表示しているビューが新しい許可を渡す（`theViewersAreToldWhenTheSettingsChangeWhatPreviewsMayDo`、`webPreviewsOffScreenAreThrownAwayWhenWhatPreviewsMayDoChanges`）。閉じたプレビューは、空のページに置き換えてから手放す。ビューが残っている間も、ページとそのスクリプトは動かない（`aClosedPreviewRunsNothing`）。
- 何をしてよいかは `WebPreviewPolicy` の 1 か所で決める。材料は設定（スクリプト: プレビューごとに許可／常に許可／常に許可しない。外部通信: 遮断／許可）と、プレビューごとの許可。プレビューごとの許可は、プレビューを閉じると消える（`scriptsAreAllowedPerPreviewUnlessTheSettingsSayOtherwise`）。
- プレビューは自分の文書から動かない。ページ全体の移動は、同じページ内（見出しへのリンク）だけ許す。web へのリンクのクリックは、プレビューでは開かずブラウザに渡す。ただし、スクリプトが動いていて外部通信を止めているときは渡さない（スクリプトもリンクをクリックでき、その URL に読んだ内容を載せられる）（`thePreviewNeverLeavesItsDocument`、`aClickedLinkToTheWebOpensTheBrowser`）。
- Markdown の中の HTML は、文字として表示する（エスケープする）。Markdown のファイルは、プレビューにスクリプトも他のタグも持ち込めない。`javascript:` や `file:` のリンクは、リンクにしない（`htmlInTheMarkdownComesOutAsText`、`linksThatAreNotPlacesAreLeftAsText`）。エスケープは Unicode スカラー単位で行う。Swift の `Character` 単位では、`<` や `>` が前後の文字と 1 文字にまとまるとエスケープされず、タグとして入り込んだ（2026-12-28、レビューの指摘。`charactersThatJoinToMarkupDoNotKeepItFromBeingEscaped`）。Markdown のプレビューでは、設定が「常に許可」でもスクリプトを動かさない。
- Mermaid の図は、利用者が設定で選んだ Mermaid（`mermaid.min.js`）で描く（2026-12-28、利用者が選択。外部依存を入れない方針のため、同梱しない）。規則は次のとおり。
  - Mermaid はスクリプトなので、プレビューの中では動かさない。画面に出さない専用の Web ビュー（`DiagramDrawer`）で動かし、受け取るのは SVG の文字列だけ。プレビューには `img` の画像として入れる。画像の中のスクリプトは動かず、外部の読み込みもしない（`aPictureTakesThePlaceOfItsCode`、`thePreviewShowsThePicturesAndFollowsTheChoiceOfTheFile`）。
  - 専用の Web ビューは、外部通信を止める規則が無ければ作らない（`nothingIsDrawnWithoutTheRulesThatKeepItOffTheNetwork`）。設定で外部通信を許可していても、ここは止めたまま。ファイルを読む手段は渡さず、空のページから動かさない。
  - 図は 1 つずつ描き、上限の 5 秒も 1 つずつに当てる。超えたら打ち切って Web ビューごと手放し、その図だけをコードのまま出す（`aDiagramThatTakesForeverIsGivenUp`、`theTextAndTheOtherDiagramsDoNotWaitForOneThatTakesForever`。止まらないスクリプトを動かしたまま手放すと、試作で 1 秒後にプロセスが終了した）。打ち切った図は覚えておき、その図か Mermaid が変わるまで試さない。まとめて描いていたときは、1 つの時間切れで全部の図がコードになった（2026-12-28、レビューの指摘）。描いている間にプロセスが落ちた図は、図のせいとは限らないので覚えず、次の編集か、プレビューかウィンドウに戻ったときに描き直す（再レビューの指摘。`aDiagramThatLostItsProcessIsTriedAgain`）。ほかの図を描いている間の編集や復帰は捨てず、一巡した後に、初めからもう一巡する。
  - 本文は図を待たない。0.3 秒で描き終わらなければ、本文と、ある分の図を先に出す（`theTextFollowsWhileADiagramIsBeingDrawn`）。その後も 0.3 秒ごとに、描けた分を足して出す（`aPictureThatIsDoneDoesNotWaitForTheNext`）。要らなくなった図（編集で変わった、プレビューを閉じた、別のタブへ移った）は、Mermaid に渡さず、描いている途中なら止める（`aDiagramThatIsNoLongerWantedIsNotDrawn`、`aPreviewThatLeftTheScreenDrawsNothing`）。変わっていない図は、編集があっても描き続ける（`editsElsewhereDoNotStartADiagramOver`。始めからやり直すと、終わらない図の後ろの図が、入力を続ける間は出ない）。取り消した図が待ち行列に残っていたときは、終わらない図を編集するたびに 5 秒ずつ遅れた（同じレビュー）。
  - 図を Mermaid に渡すのは、プレビューが今の本文から作られているときだけ。選ばれている Mermaid が替わっていないことも同じく見る（`nothingReachesAMermaidThatIsNoLongerChosen`）。確かめるのは、順番待ちと準備の後、渡す直前（`aDiagramThatIsNoLongerInTheTextDoesNotReachMermaid`。2026-12-28、再レビューの指摘）。スクリプトは渡された文字列を持ち続けられるので、後から止めても取り戻せない。プレビューは入力が止まるまで作り直さないので、前の本文のままの時間に上限は無い。はじめは「約 0.3 秒で差し替わる」とみなして見送ったが、誤りだった。
  - 準備（ファイルの読み取りと読み込み）は、図が要らなくなっても続ける（次の図にも要るため）。止めるのは、設定で別のファイルに替えたか、解除したときだけ（`anotherChoiceDoesNotWaitForTheFileBefore`）。どのファイルが選ばれているかは、全部のタブで共有する `DiagramDrawer` が持ち、設定が変わったときに直接知らせる。タブごとの記憶で判断していたときは、前のファイルを覚えているタブに戻ると、止める合図が出なかった（同じレビュー。`aPreviewThatIsShownAgainDoesNotWaitForTheFileOfAnother`、`aFileThatIsNoLongerChosenIsNotLoadedToTheEnd`、`theViewersAreToldWhenAnotherMermaidIsChosen`）。
  - 選んだ場所にあるファイルが替わったことは、本文を編集したとき、図を 1 つ描くたび、プレビューが画面に戻ったとき、ウィンドウに戻ったときに見る（`anotherFileInTheSamePlaceIsNoticedWhenThePreviewComesBack`、`aFileThatIsReplacedWhileDiagramsAreDrawnIsNoticed`、`anotherFileInTheSamePlaceIsNoticedWhenTheWindowIsTurnedToAgain`、`aFileThatIsReplacedWhileItIsLoadedIsNoticed`）。Finder で置き換えたときも、設定で同じファイルを選び直したときも、ウィンドウに戻れば気づく。ディスクが答えないか、「ファイルが無い」以外のエラーを返すときは、描けている図を残す（`picturesStayWhileTheDiskDoesNotAnswer`、`picturesStayWhenTheDiskAnswersWithAnError`）。答えないディスクは、尋ねるたびにスレッドを 1 つ占めるので、答えるまで同じことを尋ねない（`theDiskIsNotAskedTheSameAgainUntilItAnswers`。設定の画面の「読めるか」も同じ。`theDiskIsNotAskedAboutMermaidAgainUntilItAnswers`）。
  - 図がコードに戻っている間はページが短くなるので、スクロールの位置は、図がそろうまで元の位置を覚えておく。利用者が動かしたら、その位置に替える（`thePageStaysAtItsPlaceWhileAPictureIsDrawnAnew`）。覚えておくのは、出ていた画像が欠けていて、それがこれから出る間だけ。描いているかどうかでは決めない（描いている間にタブを離れると止まるため。`aPreviewThatIsLeftWhileItIsShortComesBackToItsPlace`、`aPageIsAtItsPlaceAgainAfterEditsInARow`）。欠けているかは、合計の枚数ではなく、図ごとに出ていた数で比べる（`aNewPictureDoesNotStandInForOneThatIsMissing`、`aPictureThatIsThereTwiceIsMissedOnce`）。文書そのものが短くなったときまで覚えていたら、書き足すたびにプレビューが末尾へ付いて動いた（2026-12-28、再レビューの指摘。HTML のプレビューも同じ。`aPageThatGotShorterDoesNotRunAheadWhenItGrows`、`aPageThatGotShorterStaysWhereItIs`）。動かすのは、アプリが読み込み直したときだけ。初めて出すページと、自分で読み直すページ（`<meta http-equiv="refresh">` など）は動かさない（`aPageThatScrollsItselfIsLeftThere`、`aPageThatLoadsItselfAgainStaysWhereItIs`）。
  - 1 つのページに画像として入れる図は、SVG の合計 32 MB まで。超えた分はコードのまま出す（`picturesBeyondTheLimitStayCode`）。画像は図のある場所ごとに HTML に入るので、同じ図を繰り返すだけの短い文書でも、ページがいくらでも大きくなる。
  - 図の元の文字列は、バイトの並びで比べる（`sourcesThatDifferInTheFormOfACharacterAreTwo`）。
  - 残る穴: Mermaid は利用者が選んだスクリプトで、下の「分かっている穴」（リンクのクリックを装った接続）はここにもありうる（推論。この Web ビューでは確かめていない）。README に、信頼できる配布元のものを使うよう書いた。
  - 選んだファイルはコピーせず、場所だけを設定に持つ（アプリが書く場所を増やさないため）。動かしたり消したりすると描けなくなり、設定の画面にその旨を出す。
- WebKit が止めた要求には答えない（答えると例外で落ちる）。入力中は読み込みが次々にやり直されるので、ファイルを読み終えた時点で、要求がまだ生きているかを確かめる（試作で、60 回のやり直しのうち 53 件が該当した）。
- 読み込みが終わった知らせは、アプリが次の読み込みを頼んだ後に届くことがある。最後に頼んだページが届くまで、その知らせは使わない（`aPageKeepsItsPlaceWhenTheOneBeforeItEndsLate`）。次のページのものと取り違えると、前のページでの位置を覚え、次のページを元の位置に戻さなかった（2026-12-30、全テストの中でまれに落ちるテストから見つけた）。
- ページのプロセスが落ちたら、最後に読み込んだときの位置で読み込み直す（2026-12-30、レビューの指摘。次の編集まで空白のままだった。`aPageWhoseProcessIsGoneComesBackToItsPlace`）。プロセスを落とすページで繰り返さないように、本文か許可が変わるまでに 1 回だけ（`aPageIsBroughtBackOnceForEachText`）。
- WebRTC と WebTransport は、外部通信の設定にかかわらず切る（2026-12-30。WebRTC はレビューの指摘、WebTransport はその確認で見つけた）。どちらも、住所を読み込まずに外へ送るので、通信を止める規則に掛からない（計測は `docs/measurements.md`）。切る手段は公開の API に無く、WebKit の機能の一覧（`WKPreferences` の `_features`）から名前で切る。名前が見つからない WebKit では、外部通信を止めたままスクリプトを動かさず、Mermaid の図も描かない（`aScriptHasNoWayAroundTheRules`、`mermaidHasNoWayAroundTheRules`）。
- プレビューのデータは残さない（クッキーとキャッシュを持たないデータストアを使う）。関連ファイルの応答はキャッシュさせない（隣の css を編集したら、次の読み込みで反映される）。

3D のビューア

- モデルはメインスレッドの外で読む。obj は 35 MB で約 1 秒掛かり、アクティブなタブは起動時に復元されるので、メインスレッドで読むと起動のたびに固まる。読んでいる間に閉じられたビューアには、結果を渡さない（`aModelThatArrivesAfterTheViewerWasClosedIsDropped`）。
- 64 MB を超えるファイルは読まず、「大きすぎる」と表示する（メモリがファイルの数倍になる。計測は `docs/measurements.md`。`aFileOverTheLimitIsNotRead`）。
- 読んだモデルは、原点に寄せ、いちばん長い辺を 2 にそろえる。変換行列の成分がすべて 0 のノード（Model I/O が書いた abc のメッシュがそうだった）は、単位行列に直す。直さないと 1 点に潰れて写らない。直すのはこの場合だけで、とても小さい倍率や、1 つの軸を 0 にして平たくした倍率は、ファイルのとおりに残す（`everyFormatOfTheFirstVersionIsReadCenteredAndDrawn`、`aBareModelOfAnySizeIsBroughtToTheSameSizeAndDrawn`、`onlyATransformThatIsAllZeroCountsAsCollapsed`、`aNodeScaledVerySmallOrFlatKeepsItsTransform`）。
- カメラを動かすのは自前の操作だけで、SceneKit の組み込みのカメラ操作は切る（二重に動かさない）。カメラの計算は `OrbitCamera`（`TamuCore`）にあり、描画エンジンを知らない。2 本指のドラッグは画面タッチだけに限る（指の本数の指定は、マウスやトラックパッドのドラッグを区別しない）。
- ビューは、変化があったときだけ描く（描画を続けない）。
- モデルが参照する関連ファイル（材質、テクスチャ）は、SceneKit が自分で読む。Web プレビューと違い、アプリは読む範囲を決めていない（`DocumentLocation.mayRead` を通らない）。フォルダの外を指すテクスチャも読まれる。http の URL を指すテクスチャや参照は、試した範囲では取りに行かなかった（`docs/measurements.md`）。3D のビューには、読んだ内容を外へ出す仕組み（スクリプト、通信）がないので、範囲の制限は入れていない。
  - サンドボックスを足すときは、許可のないファイルは読めないので、テクスチャが欠けたまま表示される。
  - 分かっている穴（2027-01-01、画像の上限を入れたときに見つけた）: 画素数が極端に多い画像をテクスチャに指定したモデルは、読むだけで 3 GB を超え、アプリが強制終了になりうる（437 KB の PNG を指す obj で確認）。SceneKit が読み込みの中で展開するので、画像のファイルのようには、アプリが先に断れない。防ぐには、参照する画像を先に調べるか、別のプロセスで読む必要がある。

分かっている穴（記録して残す。2026-12-10、利用者が「スクリプトだけ許可、通信は遮断のまま」を選択）

- スクリプトを許可し、外部通信を止めている状態で、スクリプトがリンクのクリックを装うと、WebKit がリンク先のホストへ接続を始める（ナビゲーションの可否を決める前。要求は送られない）。接続と名前解決は起きるので、ホスト名に少量の情報を載せることはできる。http・https・WebSocket の要求は届かない（`docs/measurements.md`）。
- 既定の静的表示では、スクリプトが動かないので、この経路はない。利用者自身がリンクをクリックしたときは、同じ接続が起きた上でブラウザが開く。

### 見送る

- 読み込みの途中で、プロセスが残ったまま WebKit が読み込みを止めたときの、読み込み直し（2026-12-30、レビューの指摘）。次に本文が変わるまで、前のページのまま残る。写しで `stopLoading` を呼ぶと起きるが、アプリが呼ぶのはビューアを閉じるときだけで、ほかに起きる操作は見つかっていない。
- 3D のタブを、ディスク上の変更に追従させる処理（大きいモデルは読むのに約 1 秒掛かり、保存のたびにそれが起きる）。開き直せば新しい内容になる。
- アプリを動かしたまま、`--draw-svg` を知らない前の版に置き換えて、svg を開いたときの扱い（2027-01-01、レビューの指摘。推測として挙がった）。前の版は、描く代わりにアプリとして起動し、その画像は出ない。前の版は配布していない。
- タブのモード（エディタ・プレビュー・左右分割）をセッションに保存する処理。次の起動では、開いたときの表示に戻る（エディタ。svg は左右分割）。
- csv の区切り文字の判定（タブやセミコロン）と、見出しのない csv の扱い。カンマ区切りで、1 行目を見出しとして表示する。
- 表のセルのコピーと、列幅の自動調整。
- プレビューの中の、フォルダ内の別のファイルへのリンクをたどる処理（タブで開くなど）。クリックしても何も起きない。
- 読み込みに 5 秒を超えてかかる Mermaid のファイルを覚えておくこと。図のある文書を編集するたびに読み込みをやり直す。本文は待たない。
- ウィンドウを離れずに、選んだ場所の Mermaid が裏で入れ替わったことに、その場で気づくこと（2026-12-28、再レビューの指摘）。次の編集か、ウィンドウに戻ったときに気づく。Finder やターミナルで入れ替えれば、ふつうはその後でウィンドウに戻る（戻った後にコピーが終わったときは、気づかない）。
- 図を別の図に入れ替え、同時に本文を短くしたときの、スクロールの位置（同じレビュー）。新しい図が出るまでは元の位置を保とうとするので、書き足すたびに末尾へ付いて動く。ページが短い理由が図か本文かを見分けるには、もっと込み入った判定が要る。
- Mermaid の図を探す処理を、メインスレッドの外へ移すこと（2026-12-28、レビューの指摘）。図の無い約 3.9 MB の Markdown で 39 ms。
- Mermaid の図の中の文字の選択とリンク（画像なので働かない）。図の拡大。ELK など、`mermaid.min.js` に入っていない部品を使う図。
- Markdown のタスクリスト、脚注、文書内の HTML の解釈。書かれたとおりの文字で出る。
- プレビューが読む関連ファイルの大きさの上限は 64 MB（全体をメモリに読むため）。それより大きい動画などは表示されない。
- プレビューが関連ファイルを読むとき、読んでよいかの判定と実際の読み取りの間に、ファイルやその親がフォルダの外へのリンクに差し替わった場合の確認（2026-12-13、レビューの指摘。推測として挙がった）。検索と同じく、リンクをたどらずに開いた 1 つのファイル記述子で確かめて読む形になる。差し替えるには、利用者のフォルダに書ける別のプロセスが要る。
- スクリプト許可時の接続を、行き先のないプロキシで止める方法。ループバック宛てには効かないことまでしか確かめられていない。
- 3D: アニメーションの再生、法線のないモデルへの法線の追加（試した範囲では、法線がなくても明るく描かれた）、64 MB を超えるモデル、glTF（計画で初版は見送り）、モデルが参照するファイルの範囲の制限。
- タブを切り替えたときのビューアの状態（pdf のページ位置など）は、保持する方式なので残る。アプリを終了すると残らない（セッションには保存しない）。

## 色分け（字句解析）

色分けは表示だけで、判定基準に当たる規則は無い。守っているのは次の 2 つ。言語の表は、コメントの切り替え（⌘/）が本文を書き換えるのにも使う。その規則は後の節にある。

- トークンは本文の中に収まり、順に並び、重ならない。エディタは二分探索で場所を探すので、順序が崩れると表示が終わらなくなる。読み違えても崩れないよう、`Lexer` の `emit` の 1 か所で守る（`theTokensAreInOrderWhereverTheTextEnds`）。
- かかる時間は本文の長さにほぼ比例する（JSX の閉じタグの検索だけは、件数の対数が掛かる）。入れ子は配列で持ち、再帰しない（別スレッドのスタックは小さい）。遅くするための本文でも変わらない（`aTextMadeToBeSlowIsNot`）。

### 見送る

- `#` で始まるコメントの判定（2026-12-13、レビューの指摘）。直前が識別子の文字か `$` のとき、コメントとして色付けしない（シェルの `$#` などを読み違えないための例外）。この例外は、`#` をコメントに使うすべての言語に掛かる。Python や Terraform の `x=1#note` は、コメントの色にならない。
- Terraform のヒアドキュメント。中の引用符はその行の終わりまで、`/*` は次の `*/` まで色が付く（`Language` のコメント）。シェルのヒアドキュメントも同じ。PHP・Ruby・Perl・Crystal のものは読む（2026-12-31）。
- 閉じるタグが後ろに足りない JSX の要素の中身（2026-12-31）。タグだけに色を付け、続きはコードとして読む。書きかけのタグで、残り全部が本文扱いになるのを防ぐため。同じ名前の要素が後ろにあると、その閉じるタグまでを本文として読む。
- JavaScript の `}` の後の `/` は、いつも正規表現の始まりとして読む（2026-12-31）。オブジェクトを割る式（`{ valueOf… } / 2`）だけを読み違え、同じ行に `/*` を含む正規表現があると、後ろの行で ⌘/ も効かなくなる。パーサーと比べた約 3,400 の実在するファイルには、当たるものが無かった。
- 字句だけでは決まらないもの（2026-12-31）: Vue の属性の中の式（文字列として色が付く）、Markdown のコードブロックの中、Ruby と Perl の正規表現、JavaScript の 1,000 文字を超える正規表現。
- 拡張子が重なる言語の見分け。`.m` は Objective-C（MATLAB ではない）、`.v` は Verilog、`.pl` は Perl、`.fs` は F# として読む。

## コメントの切り替え（2026-12-31）

⌘/ は本文を書き換える。レビューで、本文が消える例（`.bat` の `REMOVE.exe` が `OVE.exe` になった）と、コメントに見えてコードが動き続ける例（PHP のページで `// <?php … ?>` になった）が見つかった。

直した所に 3 回続けて別の例が付いたので、場合分けを足すのをやめ、結果の検算に替えた（利用者が決めた）。守るのは、**構文として正しいファイルで、選んだコードを動いたままにせず、ほかの部分も変えないこと**。書きかけのファイルで守るのは、固まらないことと、本文を失わないことだけ。

### 持ち込む

- 印を付けた本文も、外した本文も、もう一度字句解析する。付けるときは選んだ行がすべてコメントになり、どちらのときも外側の文字列とコメントが元のままのときだけ、本文を変える。`// /*` の行だけを外すと、後ろのコードがコメントになるので断る（`aCommentThatHidesTheBeginningOfAnotherStays`）。そうでなければ何も変えず、警告音だけを鳴らす（`Language.commentMarks`、`theLinesAreCommentsAfterwardsAndNothingElseChanges`）。複数行の文字列・ヒアドキュメント・コメントの途中や、その始まりか終わりだけの選択、同じ形のコメントを中に含む選択が、これで断られる。
- 文字列まで検算するのは、字句解析が複数行の文字列を正確に読める言語だけ（`Language.hasExactStrings`。JavaScript、TypeScript、PHP、Python、Ruby と、タグのある言語。行の始まりが文字列やコメントの中かどうかを、各言語のパーサーと比べた。JavaScript・TypeScript・TSX の 29 万行、PHP の 42 万行、Python の 42 万行で比べ、残った差は照合のスクリプトの数え方によるものだけだった（PHP では、属性の値が複数行の HTML と、`<` で始まるヒアドキュメントの 14 行）。2027-01-01）。ほかの言語は、コメントの境目だけを見る。引用符を 1 つ読み違えると、後ろの普通の行をすべて断ってしまうため（Go の `` `\` ``、Elixir の `?"`。`aMisreadQuoteDoesNotRefuseTheLinesBehindIt`）。
- 外すのは、印の位置から本当にコメントが始まっている行だけで、印と、その内側の空白 1 つのほかは消さない（`nothingButTheMarksIsTakenAway`）。ヒアドキュメントの中の `#{name}` や、Lua の `--[[` は外さない。2 回押すと元に戻る（`toggledTwiceTheTextIsWhatItWas`）。
- C のマクロの途中の行（`\` で終わる）は、付けるのも外すのも断る。`//` は次の行まで続く。
- 試す印は、行のある場所で選ぶ。スクリプトとスタイルはその言語、JSX の要素の中は `{/* */}`、PHP の中は `//`、専用のコメントのあるテンプレート（Blade、Twig、JSP、ERB、EJS など）はそれ。
- テンプレートのコードを含むかどうかは、字句解析でなく、選んだ行の文字で決める。ページの側から見てコメントや文字列の中でも、先に実行されるため（`aScriptWithPHPInItIsLeftAlone`）。`@verbatim` や `raw` の中と、複数行のタグの途中も断る。
- 語である印（`REM`）は、後ろが空白か行末のときだけコメントとみなす（`aCommentMarkThatIsAWordStandsAlone`）。
- コメントの入れ子を許す言語（Swift、Kotlin、Rust など。`Language.nestsComments`）では、終わりの印を数える。
- 200 万文字を超える本文は、読まない（`Lexer.limit`。色分けの上限と同じ）。言語が 1 つのファイルは検算せずにその印を使い、スクリプトや JSX の入るファイルでは何もしない。

### 見送る

- 書きかけのファイル。閉じるタグや引用符が無い間は、後ろのコードを本文や文字列として読む。推測で補う処理は、正しい本文を読み違えたので消した。
- Ruby の、行をまたぐ引用符・正規表現・`%w[ ]`。引用符は行の終わりまでしか読まない。行をまたいで読ませると、`?"` や `/"/` の読み違いが後ろへ広がり、42 万行のうち約 4,900 行を余計に断った。読まないために見落とすのは約 1,100 行。`#{` で始まる行は文字列の中なので断る（`whatRubyPutsIntoAStringIsNoComment`）。
- 上に挙げた以外の言語の、複数行の文字列の途中（Swift や Kotlin の `"""`、シェルの `'` など）。以前からと同じく印を付ける。
- JSX で、コメントにした要素の開始の行だけを外すこと。後ろのコードが要素の本文になっても断らない。断ると、`{/* </Stack> */}` のような普通の行も外せなくなる（実在する TSX 863 ファイルの約 4 万か所で試し、41 か所。2027-01-01）。
- Ruby の短い補間（`#@a`、`#$a`）で始まる、文字列の途中の行。コードをコメントにした `#@a = 1` と見分けられない。
- 1,000 文字を超える Smarty のタグの途中。
- 6 回目のレビューで挙がった、まれな書き方（2027-01-01。どれも ⌘Z で戻せる。使っていて起きたら直す）。
  - `@php (new Job())->handle();` のように、括弧で始まる Blade のブロックの中。Blade の印が付く。
  - JSX の要素の本文が `//example.org` の行で始まり、次の行が `(1): …` の形のとき。関数の型引数と読み違え、本文の `//` を外す。
  - 小文字の型引数の後に `//` を挟む関数（`<a> // c`）。後ろの行のコメントを外せない。
  - Smarty の、`\'` を含む引用符が行をまたぐとき。途中の行に `<!-- -->` が付く。
  - C の行末の `\` の後ろに空白があるとき。後ろの行までコメントに含まれることに気づかない。
  - Ruby の文字列の途中から、`#{` の行を 2 行目以降に含めて選んだとき。`# #{…}` になり、補間は動き続ける。
- PHP の `// We don't …` のように、アポストロフィのある説明のコメントを外すこと。外すとそこから文字列が始まり、後ろのコードを巻き込むので、断る。
- XML で、中に `--` を含む行。`<!-- -->` の中の `--` は、厳密なパーサーが断る。
- `.html` に書いた Django や Go の `{{ }}`。Angular などでも使い、そちらでは `<!-- -->` が効くので、断らない。

## Web サーバーの設定の見分け（2026-12-31）

`nginx`・`apache`・`apache2`・`httpd` という名前のフォルダにある `.conf` は、そのサーバーの設定とみなす。同じフォルダに置いた別の製品の設定（`fluent-bit.conf` など）も当たる。レビューは、`conf.d` や `sites-available` の中だけに絞る案だったが、見送る。`docker/nginx/default.conf` のような、よくある置き方が見分けられなくなる。間違えたときに変わるのはアイコンと色だけで、コメントの印はどれも `#`。よく一緒に置かれるものの名前だけを除く（`WebServer.otherPrograms`）。
