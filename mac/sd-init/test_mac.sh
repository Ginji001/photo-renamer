#!/bin/sh
# sdinit.py の動作確認（Macで実行）。仮想ディスクだけを使い、実物のカードには触らない
cd "$(dirname "$0")"
D=$(mktemp -d); T="python3 $PWD/sdinit.py --test"; NG=0
ok(){ if [ "$1" = 1 ]; then echo "OK $2"; else echo "NG $2"; NG=$((NG+1)); fi; }
has(){ case "$1" in *"$2"*) echo 1;; *) echo 0;; esac; }
hdiutil create -quiet -size 300m -fs "MS-DOS FAT32" -layout MBRSPUD -volname SDTEST "$D/sd.dmg"
hdiutil create -quiet -size 300m -fs ExFAT -layout MBRSPUD -volname HDTEST "$D/hd.dmg"
hdiutil attach -quiet -nobrowse "$D/sd.dmg"; hdiutil attach -quiet -nobrowse "$D/hd.dmg"
SD=/Volumes/SDTEST; HD=/Volumes/HDTEST
mk(){ python3 - "$@" <<'P'
import sys,random
p,sec,seed=sys.argv[1],int(sys.argv[2]),sys.argv[3]
b=bytearray(random.Random(seed).randbytes(20_000_000)); b[0:4]=b'RIFF'; b[200:212]=b'Jeilin  CDVR'; b[212:218]=bytes([26,12,29,10,0,sec]); open(p,'wb').write(b)
P
}
mkdir -p "$SD/DCIM/102MEDIA" "$HD/防犯カメラ/20261229"
mk "$SD/DCIM/102MEDIA/DSCF0001.AVI" 1 a; mk "$SD/DCIM/102MEDIA/DSCF0002.AVI" 2 b
cp -X "$SD/DCIM/102MEDIA/DSCF0001.AVI" "$HD/防犯カメラ/20261229/2026年12月29日_10時00分01秒.AVI"
R=$(python3 sdinit.py list); ok $([ "$(has "$R" SDTEST)$(has "$R" HDTEST)$(has "$R" VAVA)" = 000 ] && echo 1) "通常の一覧に仮想ディスク・外付けHDは出ない（${R}）"
L=$($T list); echo "  $L"; ok $([ "$(has "$L" SDTEST)$(has "$L" HDTEST)" = 10 ] && echo 1) "一覧はSDTESTだけ（防犯カメラのあるドライブは出ない）"
DEV=$(echo "$L" | cut -f1); ID=$(echo "$L" | cut -f2)
R=$($T check $DEV $ID "$D/p"); echo "$R" | head -3; ok $(has "$R" "確認できないファイルが1件") "HDに無い録画があれば止まる"
cp -X "$SD/DCIM/102MEDIA/DSCF0002.AVI" "$HD/防犯カメラ/20261229/2026年12月29日_10時00分02秒_001.AVI"
python3 -c 'import sys; f=open(sys.argv[1],"r+b"); f.seek(19500000); f.write(b"X")' "$HD/防犯カメラ/20261229/2026年12月29日_10時00分02秒_001.AVI"
R=$($T check $DEV $ID "$D/p"); ok $(has "$R" "確認できないファイルが1件") "HD側の中身が違えば止まる"
cp -X "$SD/DCIM/102MEDIA/DSCF0002.AVI" "$HD/防犯カメラ/20261229/2026年12月29日_10時00分02秒_001.AVI"
R=$($T check $DEV $ID "$D/p"); echo "  $R"; ok $([ "$(echo "$R" | cut -f1,2)" = "OK	2" ] && echo 1) "全部HDにあれば通る"
M=$(echo "$R" | cut -f3)
mkdir -p "$SD/.Trashes/501"; cp -X "$SD/DCIM/102MEDIA/DSCF0001.AVI" "$SD/.Trashes/501/x.AVI" 2>/dev/null && { R=$($T check $DEV $ID "$D/p"); ok $(has "$R" "見えないファイル") "カードのゴミ箱に録画があれば止まる"; rm -r "$SD/.Trashes/501"; } || echo "-- ゴミ箱へ書けないため省略"
echo new > "$SD/new.txt"; R=$($T erase $DEV $ID $M); ok $(has "$R" "中身が変わりました") "確認の後に増えていたら止まる"; rm "$SD/new.txt"
R=$($T check $DEV $ID "$D/p"); M=$(echo "$R" | cut -f3)
R=$(python3 sdinit.py erase $DEV $ID $M); ok $(has "$R" "見つかりません") "通常モードでは仮想ディスクを初期化できない"
HV=$(diskutil info -plist $HD | plutil -extract DeviceIdentifier raw -); HU=$(diskutil info -plist $HD | plutil -extract VolumeUUID raw -)
R=$($T erase $HV $HU $M); ok $(has "$R" "見つかりません") "録画の保存先を直接指定しても初期化できない"
if [ "$1" != "--keep" ]; then
R=$($T erase $DEV $ID $M); echo "  $R"; ok $(has "$R" "OK") "初期化できる"
hdiutil attach -quiet -nobrowse "$D/sd.dmg" 2>/dev/null; ok $([ -z "$(ls "$SD" 2>/dev/null)" ] && [ -d "$SD" ] && echo 1) "初期化後は空"
ok $([ "$(ls "$HD/防犯カメラ/20261229" | wc -l | tr -d ' ')" = 2 ] && echo 1) "HD側はそのまま"
hdiutil detach -quiet "$SD"; hdiutil detach -quiet "$HD"; rm -r "$D"
else echo "残した仮想ディスク：$D"; fi
echo "失敗 $NG"
