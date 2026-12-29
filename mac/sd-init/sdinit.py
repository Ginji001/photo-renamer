#!/usr/bin/python3
"""SDカード初期化の本体。画面は main.applescript が担当する。

使い方：
  sdinit.py list                          初期化できるSDカードの一覧（デバイス, UUID, 名前, 容量）
  sdinit.py check  <dev> <uuid> <進捗ファイル>  中身がすべてHDにあるか確認
  sdinit.py erase  <dev> <uuid> <確認番号>    確認した状態のままなら初期化して取り出す
先頭に --test を付けると、ディスクイメージ（仮想ディスク）だけを対象にする。実物のカードは選べない。

安全策：
  - 対象は「取り外せるメディア」だけ。内蔵ディスクと外付けHD（固定メディア）は候補に出ない
  - カードに残っているファイルが1件でもHDで確認できなければ止める
  - 使用量と見えるファイルの合計が合わないとき（ゴミ箱に録画が残っているとき）も止める
  - 確認の後に中身やカードが変わっていたら止める
"""
import hashlib, json, os, plistlib, re, subprocess, sys, unicodedata

MAX_SIZE = 256 * 10**9
HIDDEN_LIMIT = 12 * 10**6          # 見えない使用量の許容値（管理用ファイルの分。録画は1件16MB以上）
SAMPLE, SPOTS = 1 << 20, 8         # アプリの簡易照合と同じ：1MB×8か所
BACKUP = '防犯カメラ'
SYSTEM = {'.trashes', '.spotlight-v100', '.fseventsd', '.temporaryitems', '.documentrevisions-v100', 'system volume information'}
TEST = '--test' in sys.argv
nfc = lambda s: unicodedata.normalize('NFC', s)


class Stop(Exception):
    pass


def diskutil(*a):
    return plistlib.loads(subprocess.run(['/usr/sbin/diskutil', *a], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True).stdout)


def allowed(whole, vol):
    """初期化してよいディスクか。迷うものはすべて False"""
    if whole.get('Internal') is not False or whole.get('SystemImage'):
        return False
    if not (whole.get('RemovableMedia') is True and vol.get('RemovableMedia') is True and whole.get('WritableMedia')):
        return False
    image = whole.get('BusProtocol') == 'Disk Image' or whole.get('VirtualOrPhysical') != 'Physical'
    if image != TEST:
        return False
    if not 0 < whole.get('TotalSize', 0) <= MAX_SIZE:
        return False
    if vol.get('FilesystemType') not in ('msdos', 'exfat') or not vol.get('VolumeUUID'):
        return False
    mp = vol.get('MountPoint') or ''
    if not mp.startswith('/Volumes/'):
        return False
    return not any(nfc(n) == BACKUP for n in os.listdir(mp))      # 録画の保存先は対象にしない


def candidates():
    out = []
    for w in diskutil('list', '-plist').get('AllDisksAndPartitions', []):
        parts = w.get('Partitions') or []
        if len(parts) != 1:                                        # カードは1区画だけのものに限る
            continue
        try:
            whole, vol = diskutil('info', '-plist', w['DeviceIdentifier']), diskutil('info', '-plist', parts[0]['DeviceIdentifier'])
            if allowed(whole, vol):
                out.append(vol)
        except (subprocess.CalledProcessError, KeyError):
            continue
    return out


def find(dev, uuid):
    for v in candidates():
        if v['DeviceIdentifier'] == dev and v['VolumeUUID'] == uuid:
            return v
    raise Stop('選んだSDカードが見つかりません。挿し直してからやり直してください。')


def fail(e):
    raise e


def scan(mp):
    """カードの中身。(確認が必要なファイル, 見えているファイルの使用量, 一覧の指紋)"""
    files, used, listing = [], 0, []
    unit = os.statvfs(mp).f_frsize
    for root, dirs, names in os.walk(mp, onerror=fail):
        if root == mp:
            dirs[:] = [d for d in dirs if d.lower() not in SYSTEM]
        used += unit * (2 + len(names) * 256 // unit)              # フォルダ自身の分
        for n in names:
            p = os.path.join(root, n)
            st = os.lstat(p)
            used += (st.st_size + unit - 1) // unit * unit
            listing.append('%s\0%d\0%d' % (os.path.relpath(p, mp), st.st_size, int(st.st_mtime)))
            if n == '.DS_Store' or n.startswith('._'):
                continue
            files.append((p, st.st_size))
    return files, used, hashlib.sha256('\n'.join(sorted(listing)).encode('utf8', 'surrogateescape')).hexdigest()


def shot_name(p):
    """ドライブレコーダー（Jeilin）の録画なら、撮影日時の名前を返す"""
    with open(p, 'rb') as f:
        b = f.read(65536)
    i = b.find(b'Jeilin  CDVR')
    if i < 0 or len(b) < i + 18:
        return None
    y, mo, d, h, mi, s = b[i + 12:i + 18]
    return '%04d年%02d月%02d日_%02d時%02d分%02d秒' % (2000 + y, mo, d, h, mi, s)


def key(name):
    """同じ秒の連番（_001 など）を除いた、比べるための名前"""
    stem, ext = os.path.splitext(nfc(name))
    return re.sub(r'(秒)_\d{3,}$', r'\1', stem).lower() + ext.lower()


def backups(mp):
    """SDカード以外のドライブにある「防犯カメラ」の中身：名前 → [(パス, サイズ)]"""
    idx, found = {}, False
    card = os.stat(mp).st_dev
    for v in os.listdir('/Volumes'):
        vp = os.path.join('/Volumes', v)
        if os.path.islink(vp) or os.stat(vp).st_dev == card:
            continue
        try:
            tops = [n for n in os.listdir(vp) if nfc(n) == BACKUP]
        except OSError:
            continue
        for t in tops:
            found = True
            for root, _, names in os.walk(os.path.join(vp, t), onerror=fail):
                for n in names:
                    if not n.startswith('.'):
                        idx.setdefault(key(n), []).append(os.path.join(root, n))
    return idx, found


def same(a, b, size):
    if os.path.getsize(b) != size:
        return False
    with open(a, 'rb') as x, open(b, 'rb') as y:
        if size <= SAMPLE * SPOTS:
            offs = range(0, size, SAMPLE)
        else:
            offs = [(size - SAMPLE) * k // (SPOTS - 1) for k in range(SPOTS)]
        for o in offs:
            x.seek(o); y.seek(o)
            if x.read(SAMPLE) != y.read(SAMPLE):
                return False
    return True


def check(dev, uuid, progress):
    mp = find(dev, uuid)['MountPoint']
    files, used, mark = scan(mp)
    st = os.statvfs(mp)
    hidden = (st.f_blocks - st.f_bfree) * st.f_frsize - used
    if hidden > HIDDEN_LIMIT:
        raise Stop('SDカードに、見えないファイルが約%dMB残っています。Finderのゴミ箱に入れた録画の可能性があります。\n\nゴミ箱を開いて「DCIM」を確認し、必要なら「戻す」、不要なら「すぐに削除」をしてからやり直してください。' % (hidden // 10**6))
    if files:
        idx, found = backups(mp)
        if not found:
            raise Stop('SDカードに%d件のファイルが残っていますが、外付けHDの「%s」が見つかりません。\n\n外付けHDをつないでからやり直してください。' % (len(files), BACKUP))
        lost = []
        for i, (p, size) in enumerate(files):
            with open(progress, 'w') as f:
                f.write('%d %d' % (i, len(files)))
            names = [key(os.path.basename(p))]
            t = shot_name(p)
            if t:
                names.append(key(t + os.path.splitext(p)[1]))
            if not any(same(p, b, size) for n in dict.fromkeys(names) for b in idx.get(n, [])):
                lost.append(p)
        if lost:
            raise Stop('HDで確認できないファイルが%d件あるため、初期化しません。\n\n例：%s\n\n撮影日時リネーマーの「3 HDにコピー」を先に行ってください。' % (len(lost), os.path.relpath(lost[0], mp)))
    return '%d\t%s' % (len(files), mark)


def erase(dev, uuid, mark):
    v = find(dev, uuid)
    if scan(v['MountPoint'])[2] != mark:
        raise Stop('確認の後にSDカードの中身が変わりました。もう一度やり直してください。')
    name = v['VolumeName'] if re.fullmatch(r'[A-Z0-9_-]{1,11}', v['VolumeName'] or '') else 'SDCARD'
    fs = 'ExFAT' if v['FilesystemType'] == 'exfat' else 'MS-DOS FAT32'
    find(dev, uuid)                                                # 実行の直前にもう一度、対象を確かめる
    r = subprocess.run(['/usr/sbin/diskutil', 'eraseVolume', fs, name, dev], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if r.returncode:
        raise Stop('初期化できませんでした。\n\n' + r.stdout.decode('utf8', 'replace')[-300:])
    r = subprocess.run(['/usr/sbin/diskutil', 'eject', v['ParentWholeDisk']], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    return 'ejected' if r.returncode == 0 else 'done'


def main():
    a = [x for x in sys.argv[1:] if x != '--test']
    try:
        if a[0] == 'list':
            print('\n'.join('%s\t%s\t%s\t%.0fGB' % (v['DeviceIdentifier'], v['VolumeUUID'], v['VolumeName'], v['TotalSize'] / 10**9) for v in candidates()))
        elif a[0] == 'check':
            print('OK\t' + check(*a[1:4]))
        elif a[0] == 'erase':
            print('OK\t' + erase(*a[1:4]))
    except Stop as e:
        print('STOP\t' + str(e))
    except PermissionError as e:
        print('STOP\tドライブの中を読めませんでした（%s）。\n\n「システム設定」→「プライバシーとセキュリティ」→「ファイルとフォルダ」で、「SDカード初期化」の「リムーバブルボリューム」をオンにしてください。' % e.filename)
    except Exception as e:
        print('STOP\t確認中にエラーが出たため、初期化しません（%s: %s）。' % (type(e).__name__, e))


if __name__ == '__main__':
    main()
