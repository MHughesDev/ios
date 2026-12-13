const profiles = [
	{
		id: "mobile-17-r1",
		family: "mobile",
		version: 17,
		name: "Classic",
		features: "Compact controls and full-color icons",
	},
	{
		id: "mobile-18-r1",
		family: "mobile",
		version: 18,
		name: "Contrast",
		features: "Switch between color and dark icons in Settings",
	},
	{
		id: "mobile-26-r1",
		family: "mobile",
		version: 26,
		name: "Prism",
		features: "Translucent controls and optional clear icons",
	},
];
function version(s) {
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
