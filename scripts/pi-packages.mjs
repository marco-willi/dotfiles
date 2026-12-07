// Compares the managed Pi packages with the local Pi settings, for install.sh. It never writes
// settings.json: `pi install` does that, and keeps other settings and per-package filters.
//
//   node pi-packages.mjs plan   <managed settings.json> <agent dir>
//       prints `action <TAB> spec <TAB> detail`; action is ok, install, update, conflict or dropped
//   node pi-packages.mjs record <managed settings.json> <agent dir> <spec>...
//       remembers the specs now in place, so a later version bump is told apart from a local choice
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { basename, join, resolve } from "node:path";

const [command, managedFile, agentDir, ...specs] = process.argv.slice(2);
const stateFile = join(agentDir, "dotfiles-packages.json");

function readJson(file, fallback) {
	if (!existsSync(file)) return fallback;
	try {
		const data = JSON.parse(readFileSync(file, "utf8").replace(/^﻿/, ""));
		if (data && typeof data === "object" && !Array.isArray(data)) return data;
		throw new Error("not a JSON object");
	} catch (error) {
		console.error(`${file}: ${error.message}. Fix it and re-run; nothing was changed.`);
		process.exit(1);
	}
}

function parseNpm(source) {
	const spec = source.slice("npm:".length);
	const at = spec.lastIndexOf("@");
	return at > 0 ? { name: spec.slice(0, at), version: spec.slice(at + 1) } : { name: spec };
}

// The package a source provides, without npm scope, so that a fork, a git checkout or a local copy
// of a managed package counts as the same one and is never installed next to it.
function shortName(source) {
	let name;
	if (source.startsWith("npm:")) {
		name = parseNpm(source).name;
	} else if (/^(git:|git@|https?:|ssh:)/.test(source)) {
		name = basename(source.replace(/^git:/, "").replace(/#.*$/, "").replace(/(?<=\/[^/]*)@.*$/, "").replace(/\/+$/, "")).replace(/\.git$/, "");
	} else {
		const path = resolve(agentDir, source.replace(/^~(?=$|\/)/, homedir()));
		try {
			name = JSON.parse(readFileSync(join(path, "package.json"), "utf8")).name;
		} catch {
			name = basename(path);
		}
	}
	return String(name).replace(/^@[^/]+\//, "");
}

const managed = readJson(managedFile, {});
const unsupported = Object.keys(managed).filter((key) => key !== "packages");
const wanted = managed.packages ?? [];
if (unsupported.length || !wanted.every((s) => typeof s === "string" && s.startsWith("npm:"))) {
	console.error(`${managedFile}: only "packages" with npm: source strings is supported`);
	process.exit(1);
}
const state = readJson(stateFile, {});

if (command === "record") {
	const next = {};
	for (const spec of wanted) {
		const { name } = parseNpm(spec);
		if (specs.includes(spec)) next[name] = spec;
		else if (state[name]) next[name] = state[name];
	}
	mkdirSync(agentDir, { recursive: true });
	writeFileSync(stateFile, `${JSON.stringify(next, null, 2)}\n`);
} else if (command === "plan") {
	const local = (readJson(join(agentDir, "settings.json"), {}).packages ?? []).map((entry) =>
		typeof entry === "string" ? entry : entry.source,
	);
	const print = (action, spec, detail = "") => console.log([action, spec, detail].join("\t"));
	for (const spec of wanted) {
		const { name, version } = parseNpm(spec);
		const same = local.find((s) => s.startsWith("npm:") && parseNpm(s).name === name);
		const others = local.filter((s) => s !== same && shortName(s) === shortName(spec));
		if (others.length) {
			for (const other of others) print("conflict", spec, other);
		} else if (!same) {
			print("install", spec);
		} else if (same === spec) {
			const manifest = join(agentDir, "npm", "node_modules", name, "package.json");
			const present = existsSync(manifest) && (!version || readJson(manifest, {}).version === version);
			print(present ? "ok" : "install", spec);
		} else if (state[name] === same) {
			print("update", spec, same);
		} else {
			print("conflict", spec, same);
		}
	}
	const names = new Set(wanted.map((s) => parseNpm(s).name));
	for (const [name, spec] of Object.entries(state)) {
		if (!names.has(name) && local.includes(spec)) print("dropped", spec);
	}
} else {
	console.error("usage: pi-packages.mjs plan|record <managed settings.json> <agent dir> [spec...]");
	process.exit(2);
}
