// Builds the game from the repo (default.project.json) with rojo and publishes it to the Pharoland group's
// experience "Tiktok Trends" through the Open Cloud Places API
// (POST /universes/v1/{universeId}/places/{placeId}/versions?versionType=Published).
// Same setup as BYUAC under The Aseinators: the group owns the experience, the repo is the source of truth,
// and this script is the only way builds reach Roblox.
//
//   node tools/publish.mjs            dry run (default): build build/publish.rbxl, print what would be published
//   node tools/publish.mjs --apply    build, then publish it live to the group place
//        --saved                      with --apply: save the version without making it live
//
// Env (only for --apply): TT_OPEN_CLOUD_KEY, a key made under the Pharoland GROUP (Creator Dashboard ->
// Pharoland -> Open Cloud -> API Keys) with universe-places:write on the Tiktok Trends experience. Set it once with
//   setx TT_OPEN_CLOUD_KEY "<key>"   (its own name, so it does not replace the VW key)
// and never commit it. ROBLOX_UNIVERSE_ID / ROBLOX_PLACE_ID override the ids below.
// Publishing replaces the whole place: anything edited only in the published place (not in the repo) is lost.
// Node 20+, no dependencies.

import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = join(fileURLToPath(new URL(".", import.meta.url)), "..");
const OUT = "build/publish.rbxl"; // binary: ~200 KB vs 34 MB as XML (the XML upload got dropped)
const API = "https://apis.roblox.com/universes/v1";
// Public ids, not secrets: group Pharoland 10698236 owns experience "Tiktok Trends".
const VW = { universe: "10780387896", place: "99013562984148" }; // Tiktok Trends

function usage(code) {
	process.stdout.write(
		"usage: node tools/publish.mjs [--apply [--saved]]\n" +
			"  (no flags)  build and show what would be published; no network\n" +
			"  --apply     publish live to the Pharoland group place (needs TT_OPEN_CLOUD_KEY)\n" +
			"  --saved     with --apply, save the version without making it live\n",
	);
	process.exit(code);
}

function parseArgs(argv) {
	const opts = { apply: false, saved: false };
	for (const arg of argv) {
		if (arg === "--apply") opts.apply = true;
		else if (arg === "--saved") opts.saved = true;
		else if (arg === "--help" || arg === "-h") usage(0);
		else {
			process.stderr.write(`unknown argument: ${arg}\n`);
			usage(2);
		}
	}
	if (opts.saved && !opts.apply) {
		process.stderr.write("--saved only makes sense with --apply\n");
		usage(2);
	}
	return opts;
}

function rojoBinary() {
	if (process.env.ROJO) return process.env.ROJO;
	const exe = process.platform === "win32" ? "rojo.exe" : "rojo";
	const rokit = join(homedir(), ".rokit", "bin", exe);
	return existsSync(rokit) ? rokit : "rojo";
}

function build() {
	mkdirSync(join(ROOT, "build"), { recursive: true });
	const rojo = rojoBinary();
	const result = spawnSync(rojo, ["build", "default.project.json", "--output", OUT], { cwd: ROOT, encoding: "utf8" });
	if (result.error) throw new Error(`could not run ${rojo}: ${result.error.message}`);
	if (result.status !== 0) throw new Error(`rojo build failed:\n${result.stderr || result.stdout}`);
	const bytes = readFileSync(join(ROOT, OUT));
	if (bytes.length === 0) throw new Error(`${OUT} is empty`);
	if (bytes.length > 100 * 1024 * 1024) throw new Error(`${OUT} is over 100 MB`);
	return bytes;
}

async function publish(bytes, saved, universe, place) {
	const key = process.env.TT_OPEN_CLOUD_KEY || "";
	if (key === "") throw new Error("--apply needs TT_OPEN_CLOUD_KEY in the environment (see the top of this file)");
	const versionType = saved ? "Saved" : "Published";
	const url = `${API}/${universe}/places/${place}/versions?versionType=${versionType}`;
	for (let attempt = 1; ; attempt++) {
		let response;
		try {
			response = await fetch(url, {
				method: "POST",
				headers: { "x-api-key": key, "content-type": "application/octet-stream" },
				body: bytes,
			});
		} catch (err) {
			// network-level failure (connection dropped mid-upload, DNS, TLS): say why, retry a few times
			const why = err.cause?.code || err.cause?.message || err.message;
			if (attempt < 4) {
				process.stdout.write(`  upload failed (${why}), retrying in ${5 * attempt} s\n`);
				await new Promise((resolve) => setTimeout(resolve, 5000 * attempt));
				continue;
			}
			throw new Error(`upload failed: ${why}`);
		}
		const text = await response.text();
		if (response.ok) {
			let version = text;
			try {
				version = String(JSON.parse(text).versionNumber ?? text);
			} catch {
				// plain-text body: keep it as is
			}
			return { versionType, version };
		}
		if ((response.status === 409 || response.status === 429 || response.status >= 500) && attempt < 4) {
			const after = Number(response.headers.get("retry-after"));
			const wait = Number.isFinite(after) && after > 0 ? after * 1000 : (response.status === 409 ? 45000 : 5000) * attempt;
			process.stdout.write(`  POST ${response.status}, retrying in ${Math.round(wait / 1000)} s\n`);
			await new Promise((resolve) => setTimeout(resolve, wait));
			continue;
		}
		const hint =
			{
				401: "the key is invalid or lacks universe-places:write",
				403: "this key can't publish this place (was it made under the Pharoland group?)",
				404: "place or universe does not exist",
				409: "Roblox is busy saving this place (often while it is open in Studio); try again in a few minutes",
			}[response.status] ?? "";
		throw new Error(`publish -> ${response.status} ${hint} ${text.slice(0, 400)}`.trim());
	}
}

async function main() {
	const opts = parseArgs(process.argv.slice(2));
	const universe = process.env.ROBLOX_UNIVERSE_ID || VW.universe;
	const place = process.env.ROBLOX_PLACE_ID || VW.place;
	process.stdout.write(`publish: building default.project.json -> ${OUT}\n`);
	const bytes = build();
	process.stdout.write(`  built ${OUT} (${bytes.length} bytes)\n`);
	if (!opts.apply) {
		process.stdout.write(
			`  would POST ${API}/${universe}/places/${place}/versions?versionType=Published\n` +
				"dry run: nothing sent. Run with --apply to publish.\n",
		);
		return;
	}
	const result = await publish(bytes, opts.saved, universe, place);
	process.stdout.write(
		`done: place ${place} (universe ${universe}) -> version ${result.version} (${result.versionType})\n` +
			(opts.saved ? "  saved only: players still get the previous version\n" : `  join: https://www.roblox.com/games/${place}\n`),
	);
}

main().catch((err) => {
	process.stderr.write(`publish: ${err.message}\n`);
	process.exit(1);
});
