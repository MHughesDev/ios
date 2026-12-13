const { test } = require("node:test");
const assert = require("node:assert/strict");
const { compare } = require("./profiles");
test("numeric OS comparisons", () => {
	for (const [target, min, result] of [
		["18.10", "18.9", "meets"],
		["17.5", "17.5.1", "below"],
		["26", "26.0.0", "meets"],
		["18", "26", "below"],
		["18", "17.beta", "invalid"],
		["18..1", "17", "invalid"],
	])
		assert.equal(compare(target, min), result);
});
const { validateCatalog } = require("./mac/orbit/catalog-contract.cjs");
const catalog = require("./profiles");
test("pinned Mac interface accepts mobile catalog", () => validateCatalog(catalog, "mobile"));
test("new styles cannot replace saved mobile identities", () => {
    const profiles = catalog.profiles.slice(1);
    assert.throws(() => validateCatalog({...catalog, profiles}, "mobile"), /Lost saved profile mobile-17-r1/);
});
test("new mobile revisions can coexist with older styles", () => {
    const next = {...catalog.profiles[0], id:"mobile-17-r2"};
    validateCatalog({...catalog, profiles:[...catalog.profiles, next]}, "mobile");
});
