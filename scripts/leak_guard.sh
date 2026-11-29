#!/bin/bash
# vauban leak guard — pre-push で、push しようとしている中身に「外に出してはいけない語」が無いか確かめる。
#
# 止める語はリポに置かない。この PC の設定ファイルから読む（公開リポに語の一覧そのものを載せないため）:
#   ${VAUBAN_LEAK_PATTERNS:-${XDG_CONFIG_HOME:-$HOME/.config}/vauban/leak-patterns}
#   1行に1つの拡張正規表現（git grep -E）。# で始まる行と空行は無視。大文字小文字は区別しない。
#   例: 本名・ホームディレクトリの絶対パス・private リポのローカルパスなど
#
# 見るもの（push する ref ごと）:
#   1. push する先端のツリー全体（差分ではない。前のコミットで混ざった語も止める）
#   2. ファイル名
#   3. 今回 push するコミットの作者・メッセージ
#
# 迷ったら止める（fail closed）。設定ファイルが無い・git grep が失敗した、も止める。
# 有効化は setup.sh --leak-guard（git config vauban.leakguard true）。一度だけ素通しするなら git push --no-verify。

Z=0000000000000000000000000000000000000000
PFILE="${VAUBAN_LEAK_PATTERNS:-${XDG_CONFIG_HOME:-$HOME/.config}/vauban/leak-patterns}"

fail() { [ -n "$1" ] && echo "$1" >&2; echo "[vauban] leak guard: push を止めました（語の一覧: ${PFILE}）" >&2; exit 1; }

[ -f "$PFILE" ] || fail "[vauban] leak guard が有効なのに、止める語のファイルがありません: $PFILE"
PATTERN=$(grep -vE '^[[:space:]]*(#|$)' "$PFILE" | paste -sd '|' -)
[ -n "$PATTERN" ] || fail "[vauban] 止める語のファイルが空です: $PFILE"

while read -r local_ref local_sha remote_ref remote_sha; do
  [ "$local_sha" = "$Z" ] && continue   # ブランチの削除

  out=$(git grep -InE -i "$PATTERN" "$local_sha" 2>&1)
  case "$?" in
    0) echo "[vauban] 外に出してはいけない語が、push する中身にあります:" >&2
       echo "$out" | sed "s/^$local_sha://" >&2
       fail ;;
    1) ;;
    *) fail "[vauban] スキャンに失敗しました: $out" ;;
  esac

  names=$(git ls-tree -r --name-only "$local_sha") || fail "[vauban] ファイル一覧の取得に失敗しました"
  if hit=$(printf '%s\n' "$names" | grep -iE "$PATTERN"); then
    fail "[vauban] ファイル名に外に出してはいけない語があります:
$hit"
  fi

  # 向こうの先端が手元に無い（新規ブランチ・履歴を書き換えた後の force push）ときは、
  # どのリモートにもまだ無いコミットを全部見る（初めての push なら履歴全体）。
  # ここで range が空のまま通すと、何も見ずに通してしまう（fail open）。
  # 既に公開済みの履歴は、ここで止めても取り消せないので見ない。
  if [ "$remote_sha" = "$Z" ] || ! git cat-file -e "${remote_sha}^{commit}" 2>/dev/null; then
    range=$(git rev-list "$local_sha" --not --remotes) || fail "[vauban] コミット一覧の取得に失敗しました"
  else
    range=$(git rev-list "$remote_sha..$local_sha") || fail "[vauban] コミット一覧の取得に失敗しました"
  fi
  # 途中のコミットで足して後で消した語も、履歴ごと公開されるので止める（先端のツリーだけ見ると素通りする）。
  if [ -n "$range" ]; then
    added=$(git log -p --no-color --format= $range --no-walk=unsorted 2>&1) || fail "[vauban] 差分の取得に失敗しました: $added"
    if hit=$(printf '%s\n' "$added" | grep -E '^\+' | grep -v '^+++ ' | grep -iE "$PATTERN"); then
      fail "[vauban] 今回 push するコミットのどこかで、外に出してはいけない語が足されています（後で消していても履歴に残ります）:
$(printf '%s\n' "$hit" | head -20)"
    fi
  fi

  for sha in $range; do
    if git log -1 --format="%an%n%ae%n%cn%n%ce%n%s%n%b" "$sha" | grep -iqE "$PATTERN"; then
      fail "[vauban] コミット $(git log -1 --format='%h %s' "$sha") の作者かメッセージに、外に出してはいけない語があります"
    fi
  done
done

exit 0
