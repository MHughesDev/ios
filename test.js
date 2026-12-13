const { test } = require("node:test");
const assert = require("node:assert/strict");
const { validateCatalog } = require("./mac/orbit/catalog-contract.cjs");
const catalog = require("./profiles");
const { compare, profiles } = catalog;

test("numeric comparison is advisory, including unknown future versions", () => {
	for (const [target, min, result] of [
		["17.5", "17.5.1", "below"],
		["17.5.1", "17.5.1", "meets"],
		["18.10", "18.9", "meets"],
		["26", "26.0.0", "meets"],
		["18", "26", "below"],
		["99.2", "26", "meets"],
		["99.2", "99.10", "below"],
		["18", "17.beta", "invalid"],
		["18..1", "17", "invalid"],
		[18, "17", "invalid"],
	]) {
		assert.equal(compare(target, min), result);
	}
});

test("pinned Mac interface accepts mobile catalog", () => {
	validateCatalog(catalog, "mobile");
});

test("saved styles retain their exact visual identity and capabilities", () => {
	const expected = {
		"mobile-17-r1": ["color-icons"],
		"mobile-18-r1": ["color-icons", "dark-icons"],
		"mobile-26-r1": ["color-icons", "translucent-controls", "clear-icons"],
	};
	assert.ok(Object.isFrozen(profiles));
	for (const style of profiles) {
		assert.ok(Object.isFrozen(style));
		assert.ok(Object.isFrozen(style.uiFeatures));
		assert.equal(style.id, `mobile-${style.version}-r${style.visualRevision}`);
		assert.deepEqual(style.uiFeatures, expected[style.id]);
		assert.deepEqual(Object.keys(style).sort(), [
			"family", "features", "id", "name", "uiFeatures", "version", "visualRevision",
		]);
	}
	assert.equal(profiles.at(-1).id, "mobile-26-r1");
});

test("new styles cannot replace saved mobile identities", () => {
	const retained = profiles.slice(1);
	assert.throws(
		() => validateCatalog({ ...catalog, profiles: retained }, "mobile"),
		/Lost saved profile mobile-17-r1/,
	);
});

test("a new default revision leaves an older selection intact", () => {
	const selected = profiles[0];
	const saved = { profile: selected.id, target: "17.5.1" };
	const next = { ...selected, id: "mobile-17-r2", visualRevision: 2 };
	const expanded = [...profiles, next];
	validateCatalog({ ...catalog, profiles: expanded }, "mobile");
	assert.equal(expanded.find((p) => p.id === saved.profile), selected);
	assert.equal(compare(saved.target, "26"), "below");
});
