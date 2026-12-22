#!/usr/bin/env bash
# Usage: ./setup.sh [--no-brew]
set -eu

DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"

# 既存ファイル（シンボリックリンク以外）は .bak に退避してからリンクを張る
link() {
    local src="$DOTFILES/$1" dst="$2"
    mkdir -p "$(dirname "$dst")"
    if [[ -e "$dst" && ! -L "$dst" ]]; then
        mv "$dst" "$dst.bak.$(date +%Y%m%d%H%M%S)"
        echo "backup: $dst"
    fi
    ln -sfn "$src" "$dst"
    echo "link: $dst -> $src"
}

link zsh/.zshrc                "$HOME/.zshrc"
link zsh/.zprofile             "$HOME/.zprofile"
link git/.gitconfig            "$HOME/.gitconfig"
link vim/.vimrc                "$HOME/.vimrc"
link config/starship.toml      "$CONFIG/starship.toml"
link config/sheldon/plugins.toml "$CONFIG/sheldon/plugins.toml"
link config/atuin/config.toml  "$CONFIG/atuin/config.toml"
link config/mise/config.toml   "$CONFIG/mise/config.toml"
# aws/config は機微情報を含むため gitignore。無ければ example からコピーする
if [[ ! -e "$DOTFILES/aws/config" ]]; then
    cp "$DOTFILES/aws/config.example" "$DOTFILES/aws/config"
    echo "copy: aws/config.example -> aws/config (値を自分の環境に書き換えること)"
fi
link aws/config                "$HOME/.aws/config"
link claude/settings.json      "$HOME/.claude/settings.json"
link claude/CLAUDE.md          "$HOME/.claude/CLAUDE.md"
link ghostty/config            "$HOME/Library/Application Support/com.mitchellh.ghostty/config"
# config 内の相対パスで参照するディレクトリ
link ghostty/shaders           "$HOME/Library/Application Support/com.mitchellh.ghostty/shaders"
link ghostty/images            "$HOME/Library/Application Support/com.mitchellh.ghostty/images"

# VSCode（未インストールならスキップ）
VSCODE_USER="$HOME/Library/Application Support/Code/User"
if [[ -d "$VSCODE_USER" ]]; then
    link vscode/settings.json    "$VSCODE_USER/settings.json"
    link vscode/keybindings.json "$VSCODE_USER/keybindings.json"
fi

# Claude Code のグローバル skill は 1 つずつリンクする
# （~/.claude/skills/synced は claude.ai から同期されるディレクトリなので、skills ごとリンクはしない）
for skill in "$DOTFILES"/claude/skills/*/; do
    [[ -d "$skill" ]] || continue
    link "claude/skills/$(basename "$skill")" "$HOME/.claude/skills/$(basename "$skill")"
done
# dotfiles から消した skill のリンクを掃除
for dst in "$HOME"/.claude/skills/*; do
    if [[ -L "$dst" && ! -e "$dst" && "$(readlink "$dst")" == "$DOTFILES/claude/skills/"* ]]; then
        rm "$dst"
        echo "unlink: $dst"
    fi
done

# Claude Code のユーザー範囲 MCP サーバー (claude/mcp.json) を ~/.claude.json に登録する。
# ~/.claude.json にはセッション履歴などの状態データも含まれるため丸ごとシンボリックリンクは
# できず、claude CLI で定義だけ適用する。登録済みの名前はそのままスキップ（ローカルの変更を上書きしない）。
# HTTP サーバーは登録後、Claude Code の /mcp で一度だけ OAuth 認証が必要。
MCP_JSON="$DOTFILES/claude/mcp.json"
if [[ -f "$MCP_JSON" ]]; then
    if ! command -v claude >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
        echo "mcp: claude CLI か jq が無いため claude/mcp.json の登録をスキップします"
    else
        while IFS= read -r name; do
            if claude mcp get "$name" >/dev/null 2>&1; then
                echo "mcp: $name は登録済みのためスキップ"
                continue
            fi
            args=()
            while IFS= read -r arg; do
                args+=("$arg")
            done < <(jq -r --arg n "$name" '
                .mcpServers[$n] as $s
                | if ($s.type // "stdio") == "stdio" then
                    ["-s", "user", $n]
                    + (if ($s.env // {}) | length > 0 then ["--env"] + ([$s.env | to_entries[] | "\(.key)=\(.value)"]) else [] end)
                    + ["--", $s.command] + ($s.args // [])
                  else
                    ["-s", "user", "--transport", $s.type, $n, $s.url]
                    + (if ($s.headers // {}) | length > 0 then ["--header"] + ([$s.headers | to_entries[] | "\(.key): \(.value)"]) else [] end)
                  end
                | .[]' "$MCP_JSON")
            if [[ ${#args[@]} -gt 0 ]]; then
                claude mcp add "${args[@]}"
                echo "mcp: $name を登録しました"
            else
                echo "mcp: $name の引数構築に失敗したためスキップ" >&2
            fi
        done < <(jq -r '.mcpServers // {} | keys[]' "$MCP_JSON")
    fi
fi

if [[ "${1:-}" != "--no-brew" ]] && command -v brew >/dev/null 2>&1; then
    brew bundle --file="$DOTFILES/Brewfile"
fi

# CLI ツール（starship / fzf など）は mise で入れる
if command -v mise >/dev/null 2>&1; then
    mise install
    command -v zsh >/dev/null 2>&1 && zsh "$DOTFILES/zsh/gen-completions.zsh"
fi

if command -v sheldon >/dev/null 2>&1; then
    sheldon lock
fi
