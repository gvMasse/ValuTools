// Regenerate: node tools/generate-icons.js Media/Icons (package.json says "type": "module": copy it to a .cjs file first). Interrupt.tga and LootCouncil.tga were drawn the same way, separately.
// ValuTools tab icons: 32x32 uncompressed TGA, one colored shape with a 2px white outline and white
// details, same style as Interrupt.tga / LootCouncil.tga. Usage: node icons.js <outDir>
const fs = require("fs");
const N = 32, S = 6, BORDER = 2;
const out = process.argv[2];

const hyp = Math.hypot;
const circle = (cx, cy, r) => (x, y) => hyp(x - cx, y - cy) <= r;
const rbox = (cx, cy, hw, hh, r = 0) => (x, y) => {
	const dx = Math.max(Math.abs(x - cx) - (hw - r), 0), dy = Math.max(Math.abs(y - cy) - (hh - r), 0);
	return hyp(dx, dy) <= r && Math.abs(x - cx) <= hw && Math.abs(y - cy) <= hh;
};
const capsule = (ax, ay, bx, by, r) => (x, y) => {
	const vx = bx - ax, vy = by - ay;
	const t = Math.max(0, Math.min(1, ((x - ax) * vx + (y - ay) * vy) / (vx * vx + vy * vy)));
	return hyp(x - (ax + t * vx), y - (ay + t * vy)) <= r;
};
const poly = (pts, r) => { const segs = []; for (let i = 0; i + 1 < pts.length; i++) segs.push(capsule(...pts[i], ...pts[i + 1], r)); return any(...segs); };
const any = (...f) => (x, y) => f.some((g) => g(x, y));
const minus = (a, ...b) => (x, y) => a(x, y) && !b.some((g) => g(x, y));
const ring = (cx, cy, r0, r1, a0, a1) => (x, y) => {
	const d = hyp(x - cx, y - cy); if (d < r0 || d > r1) return false;
	const a = Math.atan2(y - cy, x - cx) * 180 / Math.PI; return a >= a0 && a <= a1;
};
const tri = (p, q, r) => (x, y) => {
	const s = (a, b) => (b[0] - a[0]) * (y - a[1]) - (b[1] - a[1]) * (x - a[0]);
	const d1 = s(p, q), d2 = s(q, r), d3 = s(r, p);
	return !((d1 < 0 || d2 < 0 || d3 < 0) && (d1 > 0 || d2 > 0 || d3 > 0));
};
const none = () => false;
const WHITE = [255, 255, 255], BLACK = [0, 0, 0];

const ICONS = {
	// Misc: wrench
	Wrench: { color: [200, 204, 214], shape: minus(any(capsule(8, 24, 20, 12, 3.6), circle(21.5, 10.5, 7)), circle(25.5, 6.5, 3.6)), detail: circle(8.5, 23.5, 1.4) },
	// Appearance: palette
	Palette: { color: [240, 110, 150], shape: minus(circle(16, 16, 13.5), circle(21, 22, 3.2)), detail: any(circle(10, 12, 2.2), circle(16, 8.5, 2.2), circle(22.5, 11.5, 2.2), circle(9, 19, 2.2)) },
	// Developer: code window
	Code: { color: [150, 140, 235], shape: rbox(16, 16, 14, 12, 3), detail: any(poly([[12.5, 12], [8, 17], [12.5, 22]], 1.3), poly([[19.5, 12], [24, 17], [19.5, 22]], 1.3), capsule(17.6, 10.5, 14.4, 23.5, 1.3)) },
	// Ability Timeline: clock
	Clock: { color: [90, 170, 240], shape: circle(16, 16, 13.5), detail: any(capsule(16, 16, 16, 8, 1.4), capsule(16, 16, 21.5, 19, 1.4)) },
	// Buff Reminders: bell
	Bell: { color: [50, 200, 180], shape: any(circle(16, 12.5, 8.5), rbox(16, 18, 9, 6), capsule(5, 23.5, 27, 23.5, 2.8), circle(16, 27.5, 3.2), circle(16, 3.8, 2.6)), detail: capsule(10.5, 18, 21.5, 18, 1.1) },
	// Cast Colors: a cast bar, part filled
	CastBar: { color: [210, 70, 220], shape: any(rbox(18, 16, 12.5, 6.5, 2), rbox(5.5, 16, 4.5, 6.5, 1.5)), detail: any(capsule(21, 12.5, 21, 19.5, 1.2), capsule(5.5, 13.5, 5.5, 18.5, 1.1)) },
	// Class Resources: three orbs
	Orbs: { color: [180, 90, 235], shape: any(circle(7.5, 21, 5.8), circle(16, 11.5, 5.8), circle(24.5, 21, 5.8)), detail: any(circle(5.7, 19.2, 1.4), circle(14.2, 9.7, 1.4), circle(22.7, 19.2, 1.4)) },
	// Cooldown Manager: hourglass
	Cooldown: { color: [100, 110, 240], shape: any(rbox(16, 4.5, 11, 2.5, 1), rbox(16, 27.5, 11, 2.5, 1), tri([7, 6], [25, 6], [16, 16.5]), tri([7, 26], [25, 26], [16, 15.5]), capsule(16, 10, 16, 22, 3)), detail: any(tri([12, 23.5], [20, 23.5], [16, 19.5]), capsule(16, 18, 16, 20, 0.8)) },
	// Player Debuffs: poison drop
	Poison: { color: [150, 210, 50], shape: any(circle(16, 20, 9.5), tri([16, 2], [7.4, 16.5], [24.6, 16.5])), detail: capsule(11.5, 18.5, 11.5, 23, 1.3) },
	// Healer Layout: cross
	Heal: { color: [70, 210, 130], shape: any(rbox(16, 16, 5, 13, 2), rbox(16, 16, 13, 5, 2)), detail: none },
	// Macro Binds: key cap with an M
	Keycap: { color: [150, 165, 195], shape: rbox(16, 16, 13.5, 13, 4), detail: poly([[10.5, 22], [10.5, 10.5], [16, 16.5], [21.5, 10.5], [21.5, 22]], 1.4) },
	// Sound Alerts: speaker
	Speaker: { color: [245, 140, 50], shape: any(rbox(7, 16, 4.5, 5.5, 1), tri([9, 10.5], [18, 3.5], [18, 28.5]), tri([9, 10.5], [9, 21.5], [18, 28.5]), ring(16, 16, 8.5, 15.5, -42, 42)), detail: none },
	// Damage Meter: three meter bars of falling length
	DamageMeter: { color: [230, 80, 70], shape: any(rbox(16, 6, 13.5, 4.4, 1.8), rbox(13, 16, 10.5, 4.4, 1.8), rbox(9.5, 26, 7, 4.4, 1.8)), detail: none },
	// Damage Meter header: reset (circular arrow)
	// Damage Meter header: segments (a list)
	// Damage Meter header: settings (gear)
	// Damage Meter footer: addon compartment (four tiles)
	DMAddons: { color: [200, 130, 235], shape: any(rbox(9, 9, 6.5, 6.5, 2), rbox(23, 9, 6.5, 6.5, 2), rbox(9, 23, 6.5, 6.5, 2), rbox(23, 23, 6.5, 6.5, 2)), detail: none },
	// Mythic+ Timer: a keystone gem
	Keystone: { color: [235, 180, 60], shape: any(tri([16, 2.5], [4, 16], [28, 16]), tri([4, 16], [28, 16], [16, 29.5])), detail: any(capsule(16, 6.5, 16, 25.5, 1.1), capsule(8.5, 16, 23.5, 16, 1.1)) },
	// Lockouts: a padlock
	Lockouts: { color: [90, 200, 120], shape: any(rbox(16, 21, 12, 9, 2.5), ring(16, 12.5, 5, 8.8, -180, 0), rbox(9, 13.5, 1.9, 3.5), rbox(23, 13.5, 1.9, 3.5)), detail: any(circle(16, 19.5, 2.4), capsule(16, 19.5, 16, 25, 1.2)) },
	// Edit Mode: four-way move arrows
	Move: { color: [90, 190, 220], shape: any(capsule(16, 7, 16, 25, 2), capsule(7, 16, 25, 16, 2), tri([16, 1.5], [10, 9], [22, 9]), tri([16, 30.5], [10, 23], [22, 23]), tri([1.5, 16], [9, 10], [9, 22]), tri([30.5, 16], [23, 10], [23, 22])), detail: none },
	// Vehicle Bar: car
	Car: { color: [210, 160, 100], shape: any(rbox(16, 19.5, 14, 5.5, 2.5), rbox(15, 12.5, 8.5, 5.5, 3), circle(9, 25, 4.2), circle(23, 25, 4.2)), detail: any(rbox(15, 12.5, 5.5, 2.4, 1), circle(9, 25, 1.6), circle(23, 25, 1.6)) },
	// Nameplates: a name line over a health bar
	Nameplate: { color: [235, 95, 95], shape: any(rbox(16, 20, 14, 6, 2.5), rbox(16, 7, 9, 3.6, 1.8)), detail: capsule(20, 16.5, 20, 23.5, 1.2) },
	// Loot & Vendor: a coin pouch
	Loot: { color: [225, 165, 60], shape: any(circle(16, 20.5, 10), tri([16, 6], [8, 17], [24, 17]), rbox(16, 9.5, 5, 1.9, 1.5), tri([9.5, 2.5], [22.5, 2.5], [16, 10.5])), detail: any(circle(16, 20.5, 3.2), capsule(12, 9.5, 20, 9.5, 0.9)) },
	// Chat tab row: a list, white so ElvUI can tint it
	TabList: { color: WHITE, edge: BLACK, shape: any(circle(5, 7, 3.6), circle(5, 16, 3.6), circle(5, 25, 3.6), capsule(14, 7, 27, 7, 3.6), capsule(14, 16, 27, 16, 3.6), capsule(14, 25, 27, 25, 3.6)), detail: none },
	// Ready check on unit frames: a black outline, readable at small sizes on any health bar color
	ReadyCheckReady: { color: [60, 210, 90], edge: BLACK, shape: poly([[6, 17], [13, 24.5], [26, 8]], 4.8), detail: none },
	ReadyCheckNotReady: { color: [230, 60, 60], edge: BLACK, shape: any(capsule(7, 7, 25, 25, 4.8), capsule(25, 7, 7, 25, 4.8)), detail: none },
	ReadyCheckWaiting: { color: [255, 200, 50], edge: BLACK, shape: any(ring(16, 10.5, 2.7, 9.7, -180, 92), circle(9.8, 10.5, 3.5), capsule(16, 16.7, 16, 17.7, 3.5), circle(16, 27.2, 4)), detail: none },
};

const OFFS = [];
for (let k = 0; k < 16; k++) OFFS.push([Math.cos(k * Math.PI / 8) * BORDER, Math.sin(k * Math.PI / 8) * BORDER]);

function render(icon) {
	const buf = Buffer.alloc(18 + N * N * 4);
	buf[2] = 2; buf.writeUInt16LE(N, 12); buf.writeUInt16LE(N, 14); buf[16] = 32; buf[17] = 40;
	for (let py = 0; py < N; py++) for (let px = 0; px < N; px++) {
		let a = 0, w = 0;
		for (let sy = 0; sy < S; sy++) for (let sx = 0; sx < S; sx++) {
			const x = px + (sx + 0.5) / S, y = py + (sy + 0.5) / S;
			if (!icon.shape(x, y)) continue;
			a++;
			if (icon.detail(x, y) || OFFS.some(([dx, dy]) => !icon.shape(x + dx, y + dy))) w++;
		}
		const i = 18 + (py * N + px) * 4, t = a || 1, c = icon.color, e = icon.edge || WHITE;
		buf[i] = Math.round((w * e[2] + (a - w) * c[2]) / t);
		buf[i + 1] = Math.round((w * e[1] + (a - w) * c[1]) / t);
		buf[i + 2] = Math.round((w * e[0] + (a - w) * c[0]) / t);
		buf[i + 3] = Math.round(255 * a / (S * S));
	}
	return buf;
}

for (const [name, icon] of Object.entries(ICONS)) fs.writeFileSync(`${out}/${name}.tga`, render(icon));
console.log(Object.keys(ICONS).join(" "));
