-- SDカード初期化：撮影日時リネーマーの「SDを初期化」ボタンから photo-renamer-sdinit:// で呼び出される
-- 確認と初期化の中身は sdinit.py。ここは画面だけを担当する
property appTitle : "SDカード初期化"
property lastEnd : missing value

on run
	my start(false)
end run

on open location theURL
	-- photo-renamer-sdinit://test は、ディスクイメージだけを対象にする動作確認用
	my start(theURL contains "://test")
end open location

on start(isTest)
	-- 起動の仕方によっては run と open location が続けて届くので、直後の2回目は無視する
	if lastEnd is not missing value and (current date) - lastEnd < 3 then return
	my main(isTest)
	set lastEnd to current date
end start

on main(isTest)
	set tool to "/usr/bin/python3 " & quoted form of (POSIX path of (path to me) & "Contents/Resources/sdinit.py")
	if isTest then set tool to tool & " --test"
	try
		activate
		set found to paragraphs of (do shell script tool & " list")
		if (count of found) is 0 or found is {""} then
			my tell_("SDカードが見つかりません。Macに挿してからやり直してください。")
			return
		end if
		set pick to item 1 of found
		if (count of found) > 1 then
			set labels to {}
			repeat with f in found
				set c to my cut(f as text)
				set end of labels to (item 3 of c) & "（" & (item 4 of c) & "・" & (item 1 of c) & "）"
			end repeat
			set ans to choose from list labels with title appTitle with prompt "初期化するSDカードを選んでください" OK button name "選ぶ" cancel button name "やめる"
			if ans is false then return
			repeat with i from 1 to count of labels
				if item i of labels is item 1 of ans then set pick to item i of found
			end repeat
		end if
		set c to my cut(pick as text)
		set dev to item 1 of c
		set uuid to item 2 of c
		set label to "「" & (item 3 of c) & "」（" & (item 4 of c) & "）"

		set res to my runCheck(tool, dev, uuid, label)
		if item 1 of res is not "OK" then
			my tell_(item 2 of res)
			return
		end if
		set n to item 2 of res
		if n is "0" then
			set info to "カードにファイルは残っていません。"
		else
			set info to "カードの" & n & "件は、すべて外付けHDにあることを確認しました。"
		end if
		display dialog "SDカード" & label & "を初期化します。" & return & return & info & return & "初期化すると元に戻せません。" with title appTitle buttons {"初期化する", "やめる"} default button "やめる" cancel button "やめる" with icon caution

		set progress description to "初期化しています…"
		set progress total steps to -1
		set res to my cut(do shell script tool & " erase " & dev & " " & uuid & " " & item 3 of res)
		if item 1 of res is not "OK" then
			my tell_(item 2 of res)
		else if item 2 of res is "ejected" then
			my tell_("初期化しました。SDカードは取り出し済みなので、そのまま抜けます。")
		else
			my tell_("初期化しました。Finderで取り出してから抜いてください。")
		end if
	on error msg number num
		if num is not -128 then my tell_("エラーが出たため中止しました。" & return & return & msg)
	end try
end main

-- 確認は数分かかることがあるので、進み具合を出し、「停止」で止められるようにする
on runCheck(tool, dev, uuid, label)
	set d to do shell script "mktemp -d"
	set pid to do shell script tool & " check " & dev & " " & uuid & " " & d & "/p > " & d & "/out 2>&1 & echo $!"
	try
		set progress description to "SDカード" & label & "の中身がHDにあるか確認しています…"
		set progress total steps to -1
		repeat
			if (do shell script "kill -0 " & pid & " 2>/dev/null && echo 1 || echo 0") is "0" then exit repeat
			set p to do shell script "cat " & d & "/p 2>/dev/null || true"
			if p is not "" then
				set progress total steps to (word 2 of p) as integer
				set progress completed steps to (word 1 of p) as integer
				set progress additional description to (word 1 of p) & " / " & (word 2 of p) & "件"
			end if
			delay 0.5
		end repeat
	on error msg number num
		do shell script "kill " & pid & " 2>/dev/null || true"
		error msg number num
	end try
	set out to do shell script "cat " & d & "/out; rm -r " & d
	return my cut(out)
end runCheck

on cut(t)
	set AppleScript's text item delimiters to tab
	set r to text items of t
	set AppleScript's text item delimiters to ""
	return r
end cut

on tell_(t)
	display dialog t with title appTitle buttons {"閉じる"} default button 1
end tell_
