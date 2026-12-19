/**
 * Secret guard for Pi tool calls.
 *
 * Pi has no built-in deny-list: `docs/security.md` is explicit that "Pi can
 * read, change, and execute files with the permissions of the account that
 * started it, and it does not ask for approval before every tool call", and
 * that the only real boundary is an OS-level sandbox. Claude Code has
 * `permissions.deny`; Pi offers only `--tools` / `--exclude-tools`, which
 * cannot express "not this path".
 *
 * The `tool_call` extension hook can, so this is Pi's equivalent of the Claude
 * deny list — the pattern set in `modules/home/ai/claude.nix`'s
 * `permissions.deny` plus the PreToolUse hook in `modules/home/ai/secret-guard.sh`.
 * Keep the three in sync when a new secret location is added.
 *
 * This is a speed bump, not a boundary. A model that wants the bytes can
 * obfuscate a path (`cat .e''nv`) and get them, which is precisely why the real
 * fix is keeping secrets off the disk. It does stop the failure mode that
 * actually happens: an agent reading the obvious file while working on
 * something else, and the contents leaving the machine through a provider.
 *
 * Blocking is unconditional — no "allow once" prompt. A secret is either
 * readable by an agent or it is not, and a dialog trains the two habits that
 * matter least: reflexively approving, and leaving secrets on disk.
 */

/** A rule that matches a filesystem path (tool args that name a file). */
interface PathRule {
  pattern: RegExp;
  label: string;
}

/** A rule that matches a shell command or a script body. */
interface TextRule {
  pattern: RegExp;
  label: string;
}

/**
 * Input keys that name a filesystem location. These are matched against the
 * strict path rules: the value *is* a path, so a bare `.env` is unambiguous.
 */
const PATH_KEYS = ["path", "file_path", "file", "cwd", "target", "source", "glob"];

/**
 * Input keys that carry text to be interpreted — a command, a script, a search
 * pattern. These get the verb-anchored rules instead, because a bare `.env`
 * inside a command is often prose (`echo .env >> .gitignore`) rather than a
 * thing being read.
 */
const TEXT_KEYS = ["command", "code", "pattern", "query", "expression", "url", "text"];

/** Paths that must never be opened, whatever the tool. */
const PATH_RULES: PathRule[] = [
  { pattern: /(?:^|\/)\.env(?:\.(?!rc$|example$|sample$|tpl$)[\w.-]+)?$/, label: "dotenv file" },
  { pattern: /(?:^|\/)terraform\.tfstate(?:\..*)?$/, label: "Terraform/OpenTofu state" },
  { pattern: /(?:^|\/)\.config\/sops(?:\/|$)/, label: "SOPS identities and secrets" },
  { pattern: /(?:^|\/)\.ssh(?:\/|$)/, label: "SSH keys and config" },
  // SSH keys are in the 1Password agent, but its local config names the vault
  // items and its Group Container holds the vault cache.
  { pattern: /(?:^|\/)\.config\/1Password(?:\/|$)/, label: "1Password CLI config" },
  { pattern: /2BUA8C4S2C\.com\.1password(?:\/|$)/, label: "1Password data" },
  { pattern: /(?:^|\/)Library\/Keychains(?:\/|$)/, label: "macOS keychain" },
  // Provider credentials, plus the stale copies older pi versions left behind.
  { pattern: /(?:^|\/)\.pi\/agent\/auth\.json(?:$|[.-])/, label: "Pi provider credentials" },
  { pattern: /(?:^|\/)\.pi\/agent\/mcp-auth\.json/, label: "Pi MCP credentials" },
  { pattern: /(?:^|\/)\.pi\/agent\/sessions(?:\/|$)/, label: "Pi session transcripts" },
  { pattern: /(?:^|\/)\.claude\.json$/, label: "Claude Code config and history" },
  { pattern: /(?:^|\/)\.claude\/\.credentials\.json$/, label: "Claude Code credentials" },
  { pattern: /(?:^|\/)\.hermes\/\.env$/, label: "Hermes secrets" },
  { pattern: /(?:^|\/)\.config\/pi\/web-search\.json$/, label: "Pi web-search API key" },
];

/**
 * Commands that dump a file's bytes. A bare `.env` in a command only counts as
 * an access when one of these is in front of it — otherwise
 * `echo .env >> .gitignore` and `grep .env .gitignore` (both legitimate) would
 * be blocked before the agent could do anything useful.
 */
const DUMP_VERB =
  "cat|bat|less|more|head|tail|nl|xxd|hexdump|od|strings|base64|source|cp|mv|install|rsync|scp|tar|zip|open";

/**
 * Characters that end a shell/JS/Python token. Splitting on these turns the
 * text into the paths it names, which then go through the same strict rules as
 * a `path` argument — far more precise than guessing with a regex, and it
 * catches the interpreter form (`open(\"/Users/x/.env\")`) that no verb list does.
 */
const TOKEN_SPLIT = /[\s"'`(),;|&<>=\[\]{}]+/;

/** Commands that reveal a secret without needing a path argument. */
const TEXT_RULES: TextRule[] = [
  {
    pattern: new RegExp(`\\b(?:${DUMP_VERB})\\b[^|;&\\n]*\\.env(?!\\w)`),
    label: "reading a dotenv file",
  },
  // `op run` and `op signin` are the sanctioned entry points; the rest print
  // secret material to stdout, which is where a transcript will keep it.
  {
    pattern: /\bop\s+(?:read|inject|item\s+(?:get|export)|document\s+get|vault\s+list)\b/,
    label: "1Password CLI secret read",
  },
  {
    pattern: /\bsops\s+(?:-d\b|--decrypt\b|decrypt\b|edit\b)/,
    label: "SOPS decryption",
  },
  {
    pattern:
      /\bsecurity\s+(?:find-generic-password|find-internet-password|dump-keychain|find-key|export)\b/,
    label: "macOS keychain read",
  },
  // The supply-chain classic: pipe a remote script straight into a shell.
  {
    pattern: /\b(?:curl|wget)\b[^|;&\n]*\|\s*(?:sudo\s+)?(?:ba|z|k|da|fi)?sh\b/,
    label: "piping a downloaded script into a shell",
  },
  {
    pattern: /\b(?:curl|wget)\b[^|;&\n]*\|\s*(?:sudo\s+)?(?:python3?|node|perl\b)/,
    label: "piping a downloaded script into an interpreter",
  },
];

/**
 * `npx pkg` / `npx -y pkg` install and run whatever the registry served a
 * moment ago. `npx pkg@1.2.3` does not.
 */
const UNPINNED_INSTALLERS = /\b(npx|bunx|uvx)\s+((?:-\S+\s+)*)([^\s@=<>~^:]+)(?=\s|$)/g;
/** `pnpm dlx pkg` / `pnpm dlx pkg@1` — the same hazard behind a different verb. */
const UNPINNED_PNPM = /\bpnpm\s+dlx\s+((?:-\S+\s+)*)([^\s@=<>~^:]+)(?=\s|$)/g;

/** Flags whose value is a command, not an argument list, so pinning is moot. */
const INSTALLER_VERBS = new Set(["npx", "bunx", "uvx"]);

function normalize(value: string): string {
  return value.replace(/^~(?=\/|$)/, "/HOME").replace(/^\.\//, "");
}

function matchPath(value: string): string | undefined {
  const candidate = normalize(value).replace(/\/+$/, "");
  for (const rule of PATH_RULES) {
    if (rule.pattern.test(candidate)) {
      return rule.label;
    }
  }
  return undefined;
}

function matchText(value: string): string | undefined {
  for (const rule of TEXT_RULES) {
    if (rule.pattern.test(value)) {
      return rule.label;
    }
  }

  // Anything that looks like a path is judged by the path rules: `/x/.env` is
  // a file access wherever it appears, `open("/Users/x/.env")` included.
  for (const token of value.split(TOKEN_SPLIT)) {
    if (token.includes("/")) {
      const hit = matchPath(token);
      if (hit) {
        return hit;
      }
    }
  }

  for (const match of value.matchAll(UNPINNED_INSTALLERS)) {
    const [, verb, flags, pkg] = match;
    // `npx -c "..."` and friends run a command line rather than a package.
    if (verb && INSTALLER_VERBS.has(verb) && !/(?:^|\s)-c\b|--call\b/.test(flags ?? "")) {
      return `unpinned ${verb} of ${pkg}`;
    }
  }
  const pnpmMatch = [...value.matchAll(UNPINNED_PNPM)][0];
  if (pnpmMatch) {
    return `unpinned pnpm dlx of ${pnpmMatch[2]}`;
  }
  return undefined;
}

/** Every string value under a key this file cares about, at any depth. */
function collectArgs(input: unknown, keys: ReadonlySet<string>, out: string[]): void {
  if (typeof input === "string" || input === null || input === undefined) {
    return;
  }
  if (Array.isArray(input)) {
    for (const item of input) {
      collectArgs(item, keys, out);
    }
    return;
  }
  if (typeof input !== "object") {
    return;
  }
  for (const [key, value] of Object.entries(input as Record<string, unknown>)) {
    if (typeof value === "string" && keys.has(key)) {
      out.push(value);
    } else {
      collectArgs(value, keys, out);
    }
  }
}

const PATH_KEY_SET = new Set(PATH_KEYS);
const TEXT_KEY_SET = new Set(TEXT_KEYS);

/** The slice of Pi's extension API this file depends on. */
interface PiApi {
  on(
    event: "tool_call",
    handler: (event: ToolCallEvent) => unknown
  ): unknown;
}

interface ToolCallEvent {
  toolName: string;
  input: Record<string, unknown>;
}

export default function (pi: PiApi): void {
  pi.on("tool_call", (event) => {
    const paths: string[] = [];
    const texts: string[] = [];
    collectArgs(event.input, PATH_KEY_SET, paths);
    collectArgs(event.input, TEXT_KEY_SET, texts);

    for (const value of paths) {
      const hit = matchPath(value);
      if (hit) {
        return {
          block: true,
          reason:
            `Blocked by secret-guard: ${event.toolName} targets a ${hit} (${value}). ` +
            "Secrets stay out of agent context; read them through the tool that " +
            "consumes them, or ask the operator to run the command themselves.",
        };
      }
    }

    for (const value of texts) {
      const hit = matchText(value);
      if (hit) {
        return {
          block: true,
          reason:
            `Blocked by secret-guard: ${hit} in ${event.toolName}. ` +
            "Pin the version, or let the operator run that themselves.",
        };
      }
    }

    return undefined;
  });
}
