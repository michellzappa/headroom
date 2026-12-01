// The house changelog tool: one file per visible change in changelog/updates/.
// Standard: standards/changelog.md in github.com/michellzappa/factory.
// App repos vendor this file into vendor/factory/ with tools/sync.mjs. Never edit
// the vendored copy: change it in the factory repo and sync again.
//
// Usage (run from anywhere inside the app repo):
//   node vendor/factory/changelog.mjs                    the updates, newest first
//   node vendor/factory/changelog.mjs --check            every file follows the standard (exit 1 on a problem)
//   node vendor/factory/changelog.mjs --require <base>   the commits since <base> change app code and add no
//                                                        update, and no "Changelog: none" opt-out (exit 1)
//   node vendor/factory/changelog.mjs --behind           commits that touch app code after the newest update
//   node vendor/factory/changelog.mjs --json             the updates as JSON, newest first (sites, apps)
//   node vendor/factory/changelog.mjs --notes <v|next> [--plain]
//                                                        release notes for one version, or the waiting updates
//   node vendor/factory/changelog.mjs --stamp <version>  write <version> into every update that has none
//
// The repo's rules are in changelog/config.json. Node built-ins only.

import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

export const KINDS = ['new', 'improved', 'fixed', 'removed'];
/** The house platform names. A repo allows a subset in its config. */
export const PLATFORMS = ['ios', 'ipad', 'mac', 'watch', 'tv', 'vision', 'web', 'android', 'windows', 'linux', 'firmware'];
export const PLATFORM_NAMES = {
  ios: 'iPhone', ipad: 'iPad', mac: 'Mac', watch: 'Apple Watch', tv: 'Apple TV', vision: 'Vision Pro',
  web: 'web', android: 'Android', windows: 'Windows', linux: 'Linux', firmware: 'device',
};
export const KIND_HEADINGS = { new: 'Added', improved: 'Changed', fixed: 'Fixed', removed: 'Removed' };
const CORE_FIELDS = ['id', 'date', 'kind', 'platforms', 'area', 'refs', 'version'];
const ID_RE = /^\d{4}-\d{2}-\d{2}-[a-z0-9][a-z0-9-]*$/;
const REF_RE = /^([a-z0-9-]+#\d+|adr-\d+)$/;
const OPT_OUT_RE = /^changelog:\s*none\b/im;
export const UPDATES = 'changelog/updates';
export const CONFIG = 'changelog/config.json';

// --- config -------------------------------------------------------------------------------------------------

/**
 * changelog/config.json. Every key is optional.
 *   platforms              the house platforms this repo ships (default: all)
 *   strictFrom             YYYY-MM-DD; updates dated before it need only a valid structure (legacy)
 *   area                   "required" | "optional" | "none" (default "none")
 *   areas                  the allowed areas; omit when the repo checks them itself
 *   version                "stamped" (a release step writes it) | "none" (default "none")
 *   extraFields            more front matter keys the repo uses, for example ["build", "commit", "feature"]
 *   legacyIdPattern        a regex for ids from before the standard, for example "^\\d+\\.\\d+\\.\\d+-\\d+$"
 *   public                 the changelog is public: no em dashes (default true)
 *   appPaths               { platform: [path prefix, ...] }: code a person sees, for --require and --behind
 *   ignorePaths            regexes for paths under appPaths that a person does not see (tests, generated code)
 *   skipTitle              a regex for PR titles that need no update (for example generated regen PRs)
 */
export function readConfig(root) {
  const file = join(root, CONFIG);
  const config = existsSync(file) ? JSON.parse(readFileSync(file, 'utf8')) : {};
  return {
    platforms: config.platforms ?? PLATFORMS,
    strictFrom: config.strictFrom ?? '0000-00-00',
    area: config.area ?? 'none',
    areas: config.areas ?? null,
    version: config.version ?? 'none',
    extraFields: config.extraFields ?? [],
    legacyIdPattern: config.legacyIdPattern ? new RegExp(config.legacyIdPattern) : null,
    public: config.public ?? true,
    appPaths: config.appPaths ?? {},
    ignorePaths: (config.ignorePaths ?? []).map((p) => new RegExp(p)),
    skipTitle: config.skipTitle ? new RegExp(config.skipTitle, 'i') : null,
  };
}

// --- update files -------------------------------------------------------------------------------------------

/** A `---` block of `key: value` lines (a value in `[a, b]` is a list), then the body. */
export function parseUpdate(text) {
  const match = /^---\n([\s\S]*?)\n---\n([\s\S]*)$/.exec(text.replace(/\r\n/g, '\n'));
  if (!match) throw new Error('starts with a --- front matter block');
  const fields = {};
  for (const line of match[1].split('\n').filter((l) => l.trim())) {
    const pair = /^([a-z][a-zA-Z_]*):\s?(.*)$/.exec(line);
    if (!pair) throw new Error(`"${line}" is not "key: value"`);
    const [, key, raw] = pair;
    if (key in fields) throw new Error(`${key} appears twice`);
    const value = raw.trim();
    if (value.startsWith('[')) {
      if (!value.endsWith(']')) throw new Error(`${key} is a list: [a, b]`);
      fields[key] = value.slice(1, -1).split(',').map((s) => s.trim()).filter(Boolean);
    } else if (value !== '') {
      fields[key] = value;
    }
  }
  return { ...fields, body: match[2].trim() };
}

/** One update as its file's text, fields in house order, extra fields after. */
export function serializeUpdate(update) {
  const out = ['---'];
  const keys = [...CORE_FIELDS, ...Object.keys(update).filter((k) => !CORE_FIELDS.includes(k) && !['body', 'file'].includes(k))];
  for (const key of keys) {
    const value = update[key];
    if (value === undefined) continue;
    out.push(`${key}: ${Array.isArray(value) ? `[${value.join(', ')}]` : value}`);
  }
  out.push('---', '', update.body, '');
  return out.join('\n');
}

/** The headline (the leading bold text) and the rest. A legacy update without one is all headline. */
export function splitBody(body) {
  const match = /^\*\*([^*]+)\*\*\s*([\s\S]*)$/.exec(body);
  if (!match) return { headline: body.replace(/\s+/g, ' ').trim(), detail: null };
  return { headline: match[1].trim(), detail: match[2].replace(/\s+/g, ' ').trim() || null };
}

/** Why one update breaks the standard; empty when it does not. */
export function updateProblems(file, u, config) {
  const p = [];
  const id = file.replace(/\.md$/, '');
  const legacy = config.legacyIdPattern?.test(id) ?? false;
  if (!ID_RE.test(id) && !legacy) p.push(`${file}: name it YYYY-MM-DD-slug.md, lower case`);
  if (u.id !== id) p.push(`${file}: id must be "${id}"`);
  if (!/^\d{4}-\d{2}-\d{2}$/.test(u.date ?? '')) p.push(`${file}: date must be YYYY-MM-DD`);
  else if (!legacy && !id.startsWith(u.date)) p.push(`${file}: date must match the file name`);
  if (!KINDS.includes(u.kind)) p.push(`${file}: kind must be one of ${KINDS.join(', ')}`);
  if (!Array.isArray(u.refs ?? [])) p.push(`${file}: refs must be a list, like [repo#12] or []`);
  else if (u.refs?.some((r) => !REF_RE.test(r))) p.push(`${file}: each ref looks like repo#12 or adr-0123`);

  const strict = (u.date ?? '') >= config.strictFrom;
  const platforms = u.platforms;
  if (platforms !== undefined || strict) {
    if (!Array.isArray(platforms) || platforms.length === 0 || platforms.some((x) => !config.platforms.includes(x))) {
      p.push(`${file}: platforms must list one or more of ${config.platforms.join(', ')}`);
    }
  }
  if (config.area === 'none' && u.area !== undefined) p.push(`${file}: this repo has no areas`);
  if (config.area === 'required' && u.area === undefined) p.push(`${file}: area is required`);
  if (u.area !== undefined && config.areas && !config.areas.includes(u.area)) {
    p.push(`${file}: area must be one of ${config.areas.join(', ')}`);
  }
  if (u.version !== undefined) {
    if (config.version !== 'stamped') p.push(`${file}: no version field in this repo`);
    else if (!/^\d+\.\d+\.\d+$/.test(u.version)) p.push(`${file}: version looks like 1.2.3`);
  }
  for (const key of Object.keys(u)) {
    if (!['body', 'file', ...CORE_FIELDS, ...config.extraFields].includes(key)) p.push(`${file}: unknown field "${key}"`);
  }
  if (!u.body) p.push(`${file}: the body is empty`);
  if (u.body?.startsWith('- ')) p.push(`${file}: the body has no "- " list marker`);
  if (strict) {
    if (!/^\*\*[^*]+\*\*/.test(u.body ?? '')) p.push(`${file}: the body starts with a bold headline`);
    if (config.public && /—/.test(u.body ?? '')) p.push(`${file}: no em dashes in public copy`);
  }
  return p;
}

export function readUpdates(root) {
  const dir = join(root, UPDATES);
  if (!existsSync(dir)) return [];
  return readdirSync(dir)
    .filter((f) => f.endsWith('.md'))
    .sort()
    .map((file) => {
      try {
        return { file, ...parseUpdate(readFileSync(join(dir, file), 'utf8')) };
      } catch (error) {
        return { file, error: `${file}: ${error.message}` };
      }
    });
}

/** Every problem in the repo's changelog, and in the vendored files when they were edited. */
export function checkRepo(root, config = readConfig(root)) {
  const problems = readUpdates(root).flatMap((u) => (u.error ? [u.error] : updateProblems(u.file, u, config)));
  return [...problems, ...vendorProblems()];
}

/** Newest first; inside a day, by id. */
export const newestFirst = (a, b) => (a.date === b.date ? a.id.localeCompare(b.id) : b.date.localeCompare(a.date));

/** The shape sites and apps render. Extra fields pass through. */
export function toJSON(u) {
  const { file, body, error, ...fields } = u;
  return { ...fields, refs: u.refs ?? [], ...splitBody(body) };
}

// --- release notes ------------------------------------------------------------------------------------------

/** The updates of one version, or the waiting ones ("next"), grouped by kind. Markdown, or plain text. */
export function releaseNotes(updates, which, { plain = false } = {}) {
  const chosen = updates.filter((u) => (which === 'next' ? u.version === undefined : u.version === which));
  const out = [];
  for (const kind of KINDS) {
    const list = chosen.filter((u) => u.kind === kind).sort(newestFirst);
    if (list.length === 0) continue;
    if (!plain) out.push(`### ${KIND_HEADINGS[kind]}`, '');
    for (const u of list) {
      const { headline, detail } = splitBody(u.body);
      const head = /[.!?]$/.test(headline) ? headline : `${headline}.`;
      out.push(plain ? `• ${head}${detail ? ` ${detail}` : ''}` : `- **${head}**${detail ? ` ${detail}` : ''}`);
    }
    if (!plain) out.push('');
  }
  return out.join('\n').trim();
}

/** Writes `version` into every update without one. Returns the ids it stamped. */
export function stamp(root, version, config = readConfig(root)) {
  if (config.version !== 'stamped') throw new Error('this repo does not stamp versions (changelog/config.json "version")');
  if (!/^\d+\.\d+\.\d+$/.test(version)) throw new Error('--stamp takes a version like 1.2.3');
  const stamped = [];
  for (const u of readUpdates(root)) {
    if (u.error) throw new Error(u.error);
    if (u.version !== undefined) continue;
    const { file, ...rest } = u;
    writeFileSync(join(root, UPDATES, file), serializeUpdate({ ...rest, version }));
    stamped.push(u.id);
  }
  return stamped;
}

// --- git gates ----------------------------------------------------------------------------------------------

const git = (root, ...args) => execFileSync('git', ['-C', root, ...args], { encoding: 'utf8', maxBuffer: 64 << 20 }).trim();
const lines = (text) => text.split('\n').filter(Boolean);

/** The platforms whose app code these paths change; empty when none. */
export function platformsOf(paths, config) {
  const seen = paths.filter((path) => !config.ignorePaths.some((re) => re.test(path)));
  return Object.entries(config.appPaths)
    .filter(([, prefixes]) => seen.some((path) => prefixes.some((prefix) => path.startsWith(prefix))))
    .map(([platform]) => platform);
}

/** Why a change needs an update file and has none, or null. */
export function missingUpdate({ title = '', body = '', messages = [], paths, added }, config) {
  if (added.some((p) => p.startsWith(`${UPDATES}/`) && p.endsWith('.md'))) return null;
  if (OPT_OUT_RE.test(body) || messages.some((m) => OPT_OUT_RE.test(m))) return null;
  if (config.skipTitle && title && config.skipTitle.test(title)) return null;
  const platforms = platformsOf(paths, config);
  if (platforms.length === 0) return null;
  return `this change touches ${platforms.join(', ')} app code and adds no file in ${UPDATES}/`;
}

/** Commits that touch app code after the day of the newest update. */
export function behind(root, updates, config) {
  const newest = updates.map((u) => u.date).sort().at(-1);
  const prefixes = Object.values(config.appPaths).flat();
  if (!newest || prefixes.length === 0) return [];
  const log = git(root, 'log', '--no-merges', `--since=${newest}T23:59:59`, '--format=%x00%h %ad %s', '--date=short', '--name-only');
  return log
    .split('\0')
    .filter(Boolean)
    .map((chunk) => {
      const [head, ...paths] = lines(chunk);
      return { head, paths };
    })
    .filter(({ head, paths }) => !OPT_OUT_RE.test(head) && platformsOf(paths, config).length > 0)
    .map(({ head }) => head);
}

// --- vendoring ----------------------------------------------------------------------------------------------

const HERE = dirname(fileURLToPath(import.meta.url));

/** Vendored files that differ from what tools/sync.mjs wrote (vendor/factory/manifest.json). */
export function vendorProblems(dir = HERE) {
  const manifestFile = join(dir, 'manifest.json');
  if (!existsSync(manifestFile)) return [];
  const manifest = JSON.parse(readFileSync(manifestFile, 'utf8'));
  return Object.entries(manifest.files)
    .filter(([name, hash]) => !existsSync(join(dir, name)) || sha256(readFileSync(join(dir, name))) !== hash)
    .map(([name]) => `vendor/factory/${name}: edited by hand. Change it in github.com/michellzappa/factory and run tools/sync.mjs`);
}

export const sha256 = (data) => createHash('sha256').update(data).digest('hex');

// --- CLI ----------------------------------------------------------------------------------------------------

function repoRoot() {
  return execFileSync('git', ['rev-parse', '--show-toplevel'], { encoding: 'utf8' }).trim();
}

function main(argv) {
  const root = repoRoot();
  const config = readConfig(root);
  const [mode, arg] = argv;
  const fail = (message) => {
    console.error(message);
    process.exitCode = 1;
  };

  if (mode === '--check') {
    const problems = checkRepo(root, config);
    for (const p of problems) console.error(p);
    if (problems.length) fail('\nOne visible change is one file in changelog/updates/. See changelog/README.md.');
    else console.log(`changelog: ${readUpdates(root).length} update(s) ok`);
    return;
  }
  if (mode === '--require') {
    if (!arg) throw new Error('--require takes the base commit, for example origin/main');
    const range = `${arg}...HEAD`;
    const why = missingUpdate(
      {
        title: process.env.PR_TITLE,
        body: process.env.PR_BODY,
        messages: lines(git(root, 'log', '--format=%B%x00', `${arg}..HEAD`)).join('\n').split('\0'),
        paths: lines(git(root, 'diff', '--name-only', range)),
        added: lines(git(root, 'diff', '--name-only', '--diff-filter=A', range)),
      },
      config,
    );
    if (why) {
      fail(
        `changelog: ${why}.\nAdd one (changelog/README.md). When a person sees nothing, put the line "Changelog: none" in the PR description or a commit message.`,
      );
    } else {
      console.log('changelog: ok');
    }
    return;
  }

  const updates = readUpdates(root);
  const broken = updates.filter((u) => u.error);
  if (broken.length) {
    for (const u of broken) console.error(u.error);
    process.exitCode = 1;
    return;
  }
  if (mode === '--behind') {
    const missing = behind(root, updates, config);
    for (const l of missing) console.log(l);
    if (missing.length) console.error(`changelog: ${missing.length} commit(s) touch app code after the newest update. Write updates for the visible ones.`);
    return;
  }
  if (mode === '--json') {
    console.log(JSON.stringify(updates.sort(newestFirst).map(toJSON), null, 2));
    return;
  }
  if (mode === '--notes') {
    if (!arg) throw new Error('--notes takes a version or "next"');
    const notes = releaseNotes(updates, arg, { plain: argv.includes('--plain') });
    if (!notes) return fail(`changelog: no update for ${arg}`);
    console.log(notes);
    return;
  }
  if (mode === '--stamp') {
    const ids = stamp(root, arg, config);
    console.log(`changelog: stamped ${ids.length} update(s) with ${arg}`);
    return;
  }
  if (mode === undefined) {
    for (const u of updates.sort(newestFirst)) console.log(`${u.date}  ${u.kind.padEnd(8)} ${splitBody(u.body).headline}`);
    return;
  }
  console.error('usage: changelog.mjs [--check | --require <base> | --behind | --json | --notes <version|next> [--plain] | --stamp <version>]');
  process.exitCode = 2;
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) main(process.argv.slice(2));
