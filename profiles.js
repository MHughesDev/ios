// Checked-in presentation metadata only. Simulator inventory belongs to Xcode.
function mobileStyle(version, visualRevision, name, features, uiFeatures) {
	return Object.freeze({
		id: `mobile-${version}-r${visualRevision}`,
		family: "mobile",
		version,
		visualRevision,
		name,
		features,
		uiFeatures: Object.freeze(uiFeatures),
	});
}

// Append a revision to change a style. The last entry defaults new workspaces.
const profiles = Object.freeze([
	mobileStyle(17, 1, "Classic", "Compact controls and full-color icons", [
		"color-icons",
	]),
	mobileStyle(18, 1, "Contrast", "Switch between color and dark icons in Settings", [
		"color-icons",
		"dark-icons",
	]),
	mobileStyle(26, 1, "Prism", "Translucent controls and optional clear icons", [
		"color-icons",
		"translucent-controls",
		"clear-icons",
	]),
]);

function version(s) {
	if (typeof s !== "string") return null;
	if (!/^(0|[1-9]\d{0,3})(\.(0|[1-9]\d{0,3})){0,2}$/.test(s)) return null;
	const [major, minor = 0, patch = 0] = s.split(".").map(Number);
	return major * 1e8 + minor * 1e4 + patch;
}
function compare(target, minimum) {
	const a = version(target),
		b = version(minimum);
	if (a === null || b === null) return "invalid";
	return a < b ? "below" : "meets";
}
if (typeof module !== "undefined")
	module.exports = { profiles, version, compare };
