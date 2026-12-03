#!/usr/bin/env bash
# Публикует APK My Archive как GitHub Release и обновляет version.json в ветке main.
# По умолчанию — только показ действий (dry-run): репозиторий, релизы и файлы
# на GitHub не создаются и не загружаются.
# Настоящая публикация: ./publish.sh --publish
# Нужны: gh (вход через `gh auth login`), git, sha256sum, python3.
set -euo pipefail

USER_LOGIN="${GITHUB_USER:-Valya404}"
REPO_NAME="${GITHUB_REPO:-myarchive-app-releases}"
REMOTE="https://github.com/${USER_LOGIN}/${REPO_NAME}.git"
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
RELEASE_DIR="$ROOT/release"
VERSION=""
APK=""
CHANGELOG=""
DO_PUBLISH=0

usage() {
  cat <<USAGE
Использование: $0 [--publish] [--version 1.6] [--apk PATH] [--changelog PATH]

  без флагов       только показать план, ничего не создавать и не загружать
  --publish        выполнить публикацию (репозиторий, релиз, version.json)
  --version X.Y    номер версии (по умолчанию берётся из имени APK или из gradle)
  --apk PATH       файл APK (по умолчанию $RELEASE_DIR/MyArchive-<версия>.apk)
  --changelog PATH текст релиза (по умолчанию $RELEASE_DIR/CHANGELOG-<версия>.txt)
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --publish) DO_PUBLISH=1; shift ;;
    --dry-run) DO_PUBLISH=0; shift ;;
    --version) VERSION="${2:-}"; shift 2 ;;
    --apk) APK="${2:-}"; shift 2 ;;
    --changelog) CHANGELOG="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Неизвестный аргумент: $1" >&2; usage; exit 2 ;;
  esac
done

if [[ -z "$VERSION" ]]; then
  if [[ -n "${APK}" && "$(basename "$APK")" =~ MyArchive-([0-9]+\.[0-9]+)\.apk ]]; then
    VERSION="${BASH_REMATCH[1]}"
  elif ls "$RELEASE_DIR"/MyArchive-*.apk >/dev/null 2>&1; then
    VERSION="$(ls -1 "$RELEASE_DIR"/MyArchive-*.apk | sed -n 's/.*MyArchive-\([0-9][0-9]*\.[0-9][0-9]*\)\.apk$/\1/p' | sort -t. -k1,1n -k2,2n | tail -1)"
  fi
fi
[[ -n "$VERSION" ]] || { echo "Не удалось определить версию. Укажите --version и --apk." >&2; exit 1; }

TAG="v${VERSION}"
ASSET="MyArchive-${VERSION}.apk"
[[ -n "$APK" ]] || APK="$RELEASE_DIR/$ASSET"
[[ -n "$CHANGELOG" ]] || CHANGELOG="$RELEASE_DIR/CHANGELOG-${VERSION}.txt"
CODE=""
if [[ -f "$ROOT/app/build.gradle" ]]; then
  CODE="$(sed -n 's/.*versionCode \([0-9][0-9]*\).*/\1/p' "$ROOT/app/build.gradle" | head -1)"
fi
[[ -n "$CODE" ]] || { echo "Не удалось прочитать versionCode из app/build.gradle." >&2; exit 1; }

APK_URL="https://github.com/${USER_LOGIN}/${REPO_NAME}/releases/download/${TAG}/${ASSET}"
MANIFEST_URL="https://raw.githubusercontent.com/${USER_LOGIN}/${REPO_NAME}/main/version.json"
SHA=""
SIZE=""
if [[ -f "$APK" ]]; then
  SIZE="$(wc -c < "$APK" | tr -d ' ')"
  SHA="$(sha256sum "$APK" | awk '{print $1}')"
else
  echo "Предупреждение: файл APK пока не найден: $APK"
fi

run() {
  if [[ "$DO_PUBLISH" -eq 1 ]]; then
    echo "+ $*"
    "$@"
  else
    echo "dry-run: $*"
  fi
}

echo "=============================================="
echo "My Archive — публикация ${TAG} (versionCode ${CODE})"
if [[ "$DO_PUBLISH" -eq 1 ]]; then
  echo "Режим: НАСТОЯЩАЯ публикация"
else
  echo "Режим: dry-run (ничего не создаём и не загружаем)"
fi
echo "Репозиторий: ${USER_LOGIN}/${REPO_NAME}  (публичный)"
echo "APK:         ${APK}"
[[ -n "$SIZE" ]] && echo "Размер:      ${SIZE} байт (~$(awk -v s="$SIZE" 'BEGIN{printf "%.1f", s/1048576}') МБ), лимит GitHub — 2 ГБ на файл"
[[ -n "$SHA"  ]] && echo "sha256:      ${SHA}"
echo "Changelog:   ${CHANGELOG}"
echo "Тег релиза:  ${TAG}"
echo "Файл релиза: ${ASSET}"
echo "apkUrl:      ${APK_URL}"
echo "version.json:${MANIFEST_URL}"
echo "=============================================="

if ! command -v gh >/dev/null; then
  echo "Нужна утилита gh." >&2
  exit 1
fi
GH_OK=0
if gh auth status >/dev/null 2>&1; then
  GH_OK=1
  echo "gh: вход есть ($(gh api user --jq .login 2>/dev/null || echo неизвестно))"
else
  echo "gh: входа нет. Перед настоящей публикацией выполните: gh auth login"
  echo "    (нужны права на создание репозитория и релизов в аккаунте ${USER_LOGIN})"
fi

if [[ ! -f "$APK" ]]; then
  echo "Нет APK — публикацию продолжать нельзя."
  [[ "$DO_PUBLISH" -eq 1 ]] && exit 1
fi
if [[ ! -f "$CHANGELOG" ]]; then
  echo "Нет файла журнала изменений: $CHANGELOG"
  [[ "$DO_PUBLISH" -eq 1 ]] && exit 1
fi

# 1) Репозиторий
echo
echo "Шаг 1. Репозиторий ${USER_LOGIN}/${REPO_NAME}"
if [[ "$GH_OK" -eq 1 ]] && gh repo view "${USER_LOGIN}/${REPO_NAME}" >/dev/null 2>&1; then
  echo "Репозиторий уже есть."
else
  echo "Репозитория ещё нет. Будет создан публичный репозиторий без вики."
  run gh repo create "${USER_LOGIN}/${REPO_NAME}" --public \
    --description "Релизы приложения My Archive — архив рассказов 18+" \
    --disable-wiki
fi

# 2) Локальный git и README
echo
echo "Шаг 2. Ветка main: README.md, .gitignore и version.json (после релиза)"
run git -C "$HERE" init -b main
if [[ "$DO_PUBLISH" -eq 1 ]]; then
  if git -C "$HERE" remote get-url origin >/dev/null 2>&1; then
    git -C "$HERE" remote set-url origin "$REMOTE"
  else
    git -C "$HERE" remote add origin "$REMOTE"
  fi
else
  echo "dry-run: git -C \"$HERE\" remote add/set-url origin $REMOTE"
fi

# 3) Сначала релиз с APK, чтобы apkUrl уже существовал, когда обновится version.json
echo
echo "Шаг 3. GitHub Release ${TAG} с файлом ${ASSET} и текстом из changelog"
if [[ "$GH_OK" -eq 1 ]] && gh release view "$TAG" --repo "${USER_LOGIN}/${REPO_NAME}" >/dev/null 2>&1; then
  echo "Релиз ${TAG} уже есть. Повторно не создаём."
else
  run gh release create "$TAG" \
    --repo "${USER_LOGIN}/${REPO_NAME}" \
    --title "My Archive ${VERSION}" \
    --notes-file "$CHANGELOG" \
    "$APK#${ASSET}"
fi

# 4) version.json — только после того, как APK уже на месте
echo
echo "Шаг 4. Обновить version.json и отправить в ветку main"
MANIFEST_TMP="$HERE/version.json"
write_manifest() {
  python3 - "$MANIFEST_TMP" "$CODE" "$VERSION" "$APK_URL" "$SHA" "$CHANGELOG" <<'PY'
import json, sys, pathlib
out, code, name, url, sha, cl = sys.argv[1:]
lines = []
for raw in pathlib.Path(cl).read_text(encoding="utf-8").splitlines():
    t = raw.strip()
    if t.startswith("•"):
        lines.append(t.lstrip("• ").strip())
    elif t.startswith("- "):
        lines.append(t[2:].strip())
payload = {
    "versionCode": int(code),
    "versionName": name,
    "apkUrl": url,
    "sha256": sha,
    "changelog": lines,
}
pathlib.Path(out).write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
print("записан", out)
PY
}
if [[ -n "$SHA" && -f "$CHANGELOG" ]]; then
  if [[ "$DO_PUBLISH" -eq 1 ]]; then
    write_manifest
  else
    echo "dry-run: записать $MANIFEST_TMP (versionCode=$CODE, versionName=$VERSION,"
    echo "         apkUrl=$APK_URL, sha256=$SHA, changelog из $CHANGELOG)"
  fi
  cp_dest="$RELEASE_DIR/version.json"
  if [[ "$DO_PUBLISH" -eq 1 ]]; then
    cp -f "$MANIFEST_TMP" "$cp_dest"
  else
    echo "dry-run: скопировать version.json также в $cp_dest"
  fi
fi

run git -C "$HERE" add README.md .gitignore version.json publish.sh
run git -C "$HERE" diff --cached --quiet || git -C "$HERE" status --short
if [[ "$DO_PUBLISH" -eq 1 ]]; then
  if git -C "$HERE" diff --cached --quiet; then
    echo "Нечего коммитить."
  else
    git -C "$HERE" -c user.useConfigOnly=true commit -m "version.json ${TAG}" || \
      git -C "$HERE" commit -m "version.json ${TAG}"
  fi
  git -C "$HERE" push -u origin main
else
  echo "dry-run: git -C \"$HERE\" add README.md .gitignore version.json publish.sh"
  echo "dry-run: git -C \"$HERE\" commit -m \"version.json ${TAG}\""
  echo "dry-run: git -C \"$HERE\" push -u origin main"
fi

echo
if [[ "$DO_PUBLISH" -eq 1 ]]; then
  echo "Готово. Манифест: $MANIFEST_URL"
  echo "Релиз: https://github.com/${USER_LOGIN}/${REPO_NAME}/releases/tag/${TAG}"
else
  echo "Dry-run завершён. Чтобы опубликовать по-настоящему, сначала нужен вход"
  echo "  gh auth login"
  echo "и явное подтверждение, затем:"
  echo "  $0 --publish --version ${VERSION} --apk \"$APK\""
fi
