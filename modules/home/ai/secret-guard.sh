#!/usr/bin/env bash
#
# Secret guard for Claude Code tool calls.
#
# Claude Code is asked to deny secret paths through `permissions.deny`, but a
# deny list is only as good as its glob semantics and it cannot express
# "do not read a .env from any directory". This hook is the deterministic half:
# it sees the actual tool input and exits 2 to block, which Claude Code reports
# back to the model as the reason.
#
# It mirrors `modules/home/ai/pi-extensions/secret-guard.ts`, which does the same
# job for Pi through the `tool_call` extension hook. Keep the two pattern sets in
# sync when a new secret location appears.
#
# This is a speed bump, not a boundary. An agent that wants the bytes can
# obfuscate a path (`cat .e''nv`) and get them; the real fix is keeping secrets
# off the disk. What it does stop is the failure mode that actually happens: an
# agent reading the obvious file while doing something else, and the contents
# leaving the machine through a provider.
#
# Hook contract: JSON on stdin, exit 0 to allow, exit 2 to block with stderr as
# the message shown to the model.

set -uo pipefail

# Suffixes that hold references rather than secrets, and so stay readable: the
# `.env.tpl` files that carry `op://` references and the example/sample files
# that carry nothing at all.
ALLOWED_SUFFIXES=(.envrc .env.example .env.sample .env.tpl)

# Paths that must never be opened, whatever the tool.
is_secret_path() {
	local path=$1 suffix

	# A bare relative path and an absolute one are the same thing to the rules;
	# only the leading `./` needs to go.
	path=${path#./}

	for suffix in "${ALLOWED_SUFFIXES[@]}"; do
		if [[ $path == *"$suffix" ]]; then
			return 1
		fi
	done

	case $path in
	# `.env`, `x.env` and `x.env.local` all end in `.env` or `.env.<ext>`, so
	# this one arm covers every dotenv file at any depth — including
	# `~/.hermes/.env`, which needs no arm of its own.
	.env | *.env | *.env.*) return 0 ;;
	# Local OpenTofu/Terraform state can hold resolved secret values and topology.
	terraform.tfstate | terraform.tfstate.* | */terraform.tfstate | */terraform.tfstate.*) return 0 ;;
	.config/sops | .config/sops/* | */.config/sops | */.config/sops/*) return 0 ;;
	.ssh | .ssh/* | */.ssh | */.ssh/*) return 0 ;;
	.config/1Password | .config/1Password/* | */.config/1Password | */.config/1Password/*) return 0 ;;
	*2BUA8C4S2C.com.1password*) return 0 ;;
	Library/Keychains | Library/Keychains/* | */Library/Keychains | */Library/Keychains/*) return 0 ;;
	.pi/agent/auth.json | .pi/agent/auth.json.* | */.pi/agent/auth.json | */.pi/agent/auth.json.*) return 0 ;;
	.pi/agent/mcp-auth.json* | */.pi/agent/mcp-auth.json*) return 0 ;;
	.pi/agent/sessions | .pi/agent/sessions/* | */.pi/agent/sessions | */.pi/agent/sessions/*) return 0 ;;
	.claude.json | */.claude.json | .claude/.credentials.json | */.claude/.credentials.json) return 0 ;;
	.config/pi/web-search.json | */.config/pi/web-search.json) return 0 ;;
	esac

	return 1
}

# Commands that dump a file's bytes. A bare `.env` in a command only counts as
# an access when one of these is in front of it, so `echo .env >> .gitignore`
# stays allowed.
DUMP_VERB='(cat|bat|less|more|head|tail|nl|xxd|hexdump|od|strings|base64|source|cp|mv|install|rsync|scp|tar|zip|open)'

# Commands that reveal a secret without needing a path argument, as
# "label<TAB>extended-regex" pairs. The tab keeps the labels out of the regexes.
declare -a TEXT_PATTERNS=(
	# Reading a dotenv file by name, with no directory component.
	"a dotenv read	(^|[^[:alnum:]_])${DUMP_VERB}([^[:alnum:]_]|$)[^|;&]*\\.env([^[:alnum:]_]|$)"
	# `op run` and `op signin` are the sanctioned entry points; the rest print
	# secret material to stdout, which is where a transcript will keep it.
	"a 1Password CLI secret read	(^|[^[:alnum:]_])op[[:space:]]+(read|inject|item[[:space:]]+(get|export)|document[[:space:]]+get|vault[[:space:]]+list)([^[:alnum:]_]|$)"
	"a SOPS decryption	(^|[^[:alnum:]_])sops[[:space:]]+(-d|--decrypt|decrypt|edit)([^[:alnum:]_]|$)"
	"a macOS keychain read	(^|[^[:alnum:]_])security[[:space:]]+(find-generic-password|find-internet-password|dump-keychain|find-key|export)([^[:alnum:]_]|$)"
	# The supply-chain classic: pipe a remote script straight into a shell.
	"a download piped into a shell	(^|[^[:alnum:]_])(curl|wget)([^[:alnum:]_]|$)[^|;&]*\\|[[:space:]]*(sudo[[:space:]]+)?(ba|z|k|da|fi)?sh([^[:alnum:]_]|$)"
	"a download piped into an interpreter	(^|[^[:alnum:]_])(curl|wget)([^[:alnum:]_]|$)[^|;&]*\\|[[:space:]]*(sudo[[:space:]]+)?(python3?|node|perl)([^[:alnum:]_]|$)"
)

# `npx pkg` installs and runs whatever the registry served a moment ago;
# `npx pkg@1.2.3` does not. `-c` / `--call` run a command line instead of a
# package, so pinning is moot there.
UNPINNED_INSTALLER='(^|[^[:alnum:]_])(npx|bunx|uvx|pnpm[[:space:]]+dlx)[[:space:]]+((-[^[:space:]]+[[:space:]]+)*)([^[:space:]@=<>~^:]+)([[:space:]]|$)'

# Characters that end a path inside a shell command, so the text can be split
# into the tokens it names.
TOKEN_DELIMITERS=$' \t\n"\'`(),;|&<>='

block() {
	printf 'Blocked by secret-guard: %s\n' "$1" >&2
	exit 2
}

input=$(cat)
tool=$(jq -r '.tool_name // empty' <<<"$input" 2>/dev/null)
[[ -n $tool ]] || exit 0

# The argument that names a location, for every tool that takes one.
target=$(jq -r '.tool_input.file_path // .tool_input.path // .tool_input.notebook_path // empty' <<<"$input" 2>/dev/null)
if [[ -n $target ]]; then
	if is_secret_path "$target"; then
		block "$tool targets a secret path ($target)"
	fi
fi

command=$(jq -r '.tool_input.command // empty' <<<"$input" 2>/dev/null)
if [[ -n $command ]]; then
	for entry in "${TEXT_PATTERNS[@]}"; do
		label=${entry%%$'\t'*}
		pattern=${entry#*$'\t'}
		if grep -Eq "$pattern" <<<"$command"; then
			block "$label in Bash ($command)"
		fi
	done

	# Anything shaped like a path is judged by the path rules, so the interpreter
	# form (`python -c 'print(open("/Users/me/.env").read())'`) is covered by the
	# same list rather than by a verb guess.
	while IFS= read -r token; do
		[[ $token == */* ]] || continue
		if is_secret_path "$token"; then
			block "Bash names a secret path ($token)"
		fi
	done < <(tr "$TOKEN_DELIMITERS" '\n' <<<"$command")

	if grep -Eq "$UNPINNED_INSTALLER" <<<"$command"; then
		# `-c` / `--call` run a command line instead of fetching a package.
		if ! grep -Eq '(^|[^[:alnum:]_])(npx|bunx|uvx|pnpm[[:space:]]+dlx)[[:space:]]+((-[^[:space:]]+[[:space:]]+)*)(-c|--call)([[:space:]]|$)' <<<"$command"; then
			block "an unpinned installer command in Bash ($command)"
		fi
	fi
fi

exit 0
