// A toy version of the randomizer: the same seed always builds the same car.
(() => {
  const words = {
    en: {
      coupe: "a coupe", pickup: "a pickup", van: "a van", hatch: "a small hatchback", bus: "a bus",
      road: "road wheels", offroad: "off-road wheels", small: "tiny wheels", bare: "wheels without tires",
      mixed: (front, rear) => `${front} in front and ${rear} behind`,
      wing: "a wing", lights: "a light bar", antennas: "two antennas", spare: "a spare wheel on the roof",
      stack: "an exhaust stack", bumper: "a truck bumper", ram: "a bull bar",
      list: (body, rest) => `You got ${body} with ${rest}.`, and: " and ",
    },
    pt: {
      coupe: "um cupê", pickup: "uma picape", van: "uma van", hatch: "um hatch pequeno", bus: "um ônibus",
      road: "rodas de rua", offroad: "rodas de trilha", small: "rodinhas", bare: "rodas sem pneu",
      mixed: (front, rear) => `${front} na frente e ${rear} atrás`,
      wing: "um aerofólio", lights: "uma barra de luzes", antennas: "duas antenas", spare: "um estepe no teto",
      stack: "um escapamento vertical", bumper: "para-choque de caminhão", ram: "um quebra-mato",
      list: (body, rest) => `Saiu ${body} com ${rest}.`, and: " e ",
    },
  };
  const paints = ["#f36a21", "#2f7fb5", "#7d4a48", "#5d8f3a", "#e0b32e", "#8d9498", "#3f4d8c", "#b52f2b"];
  // Side views facing right, with the ground at y = 270.
  const bodies = {
    coupe: { shell: "M96 214 L100 172 Q104 160 122 158 L236 148 Q286 104 344 100 L402 100 Q446 104 488 148 L590 162 Q622 170 626 196 L626 214 Z",
      glass: "M258 148 Q296 114 340 111 L356 111 L356 148 Z M368 111 L400 111 Q436 116 466 148 L368 148 Z",
      wheels: [196, 526], roof: [300, 420, 100], deck: [140, 157], rear: 96, front: 626 },
    pickup: { shell: "M86 214 L86 146 L318 146 L330 96 Q334 84 350 84 L436 84 Q450 86 460 98 L494 144 L606 156 Q630 162 632 186 L632 214 Z",
      glass: "M344 144 L352 100 L394 100 L394 144 Z M406 100 L434 100 L466 144 L406 144 Z",
      wheels: [186, 536], roof: [346, 438, 84], deck: [120, 146], rear: 86, front: 632 },
    van: { shell: "M92 214 L92 72 Q94 56 112 56 L446 56 Q474 58 492 82 L540 142 L606 158 Q628 166 628 188 L628 214 Z",
      glass: "M404 138 L404 76 L442 76 Q460 78 472 94 L506 138 Z M296 76 L388 76 L388 138 L296 138 Z",
      wheels: [186, 526], roof: [130, 440, 56], deck: [122, 56], rear: 92, front: 628 },
    hatch: { shell: "M168 214 L166 156 L196 98 Q204 84 222 84 L384 84 Q414 88 438 116 L464 148 L538 160 Q562 168 564 190 L564 214 Z",
      glass: "M206 144 L226 100 L306 100 L306 144 Z M320 100 L380 100 Q400 104 414 122 L432 144 L320 144 Z",
      wheels: [240, 490], roof: [226, 386, 84], deck: [196, 92], rear: 166, front: 564 },
    bus: { shell: "M56 214 L56 48 Q58 30 78 30 L624 30 Q646 32 650 54 L662 150 L662 214 Z",
      glass: "M84 60 H190 V122 H84 Z M204 60 H310 V122 H204 Z M324 60 H430 V122 H324 Z M444 60 H550 V122 H444 Z M566 60 H630 L638 138 H566 Z",
      wheels: [176, 548], roof: [90, 600, 30], deck: [92, 30], rear: 56, front: 662 },
  };
  const wheels = {
    road: { r: 40, tire: 13 }, offroad: { r: 58, tire: 24 }, small: { r: 25, tire: 8 }, bare: { r: 27, tire: 0 },
  };

  const $ = id => document.getElementById(id);
  const hash = text => {
    let h = 2166136261;
    for (const c of text) h = Math.imul(h ^ c.charCodeAt(0), 16777619);
    return h >>> 0;
  };
  const generator = seed => () => {
    seed = (seed + 0x6d2b79f5) | 0;
    let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };

  function build(seed, level) {
    const next = generator(hash(`${seed}/${level}`));
    const pick = list => list[Math.floor(next() * list.length)];
    const body = pick(level === 1 ? ["coupe", "hatch", "pickup"] : Object.keys(bodies));
    const kinds = level === 1 ? ["road"] : level === 2 ? ["road", "offroad"] : Object.keys(wheels);
    const front = pick(kinds);
    const rear = level > 2 && next() < level * 0.17 ? pick(kinds) : front;
    const extras = ["wing", "lights", "antennas", "spare", "stack", "bumper", "ram"].filter(() => next() < [0, .12, .22, .38, .62][level]);
    return { body, front, rear, paint: pick(paints), extras };
  }

  function wheel(x, kind) {
    const { r, tire } = wheels[kind];
    const y = 270 - r, rim = r - tire;
    const spokes = [0, 36, 72, 108, 144].map(a => `<path d="M${x - rim * .8} ${y}H${x + rim * .8}" transform="rotate(${a} ${x} ${y})" stroke="#6d7175" stroke-width="${rim * .16}"/>`).join("");
    const lugs = kind === "offroad" ? `<circle cx="${x}" cy="${y}" r="${r - 3}" fill="none" stroke="#1d1a18" stroke-width="7" stroke-dasharray="11 7"/>` : "";
    return `<g>${tire ? `<circle cx="${x}" cy="${y}" r="${r - (lugs ? 4 : 0)}" fill="#1d1a18"/>${lugs}` : ""}<circle cx="${x}" cy="${y}" r="${rim}" fill="#c9cccd"/>${spokes}<circle cx="${x}" cy="${y}" r="${rim * .22}" fill="#4a4d50"/></g>`;
  }

  function draw(car) {
    const b = bodies[car.body];
    const [rx, fx] = b.wheels, [r0, r1, roof] = b.roof, [dx, dy] = b.deck;
    const height = kind => Math.max(-12, (wheels[kind].r - 40) * 1.1);
    const rise = [height(car.rear), height(car.front)];
    const tilt = Math.atan2(rise[0] - rise[1], fx - rx) * 180 / Math.PI;
    // Tall bodies get short antennas, so that they stay below the headline.
    const mast = Math.min(96, roof - Math.max(...rise) + 14);
    const parts = {
      wing: `<path d="M${dx + 6} ${dy + 2}L${dx - 4} ${dy - 34}M${dx + 34} ${dy + 2}L${dx + 24} ${dy - 34}" stroke="#241710" stroke-width="5"/><path d="M${dx - 34} ${dy - 40}L${dx + 50} ${dy - 32}L${dx + 50} ${dy - 25}L${dx - 34} ${dy - 29}Z" fill="#241710"/><path d="M${dx - 38} ${dy - 54}h9v36h-9z" fill="#241710"/>`,
      lights: `<path d="M${r1 - 74} ${roof - 4}h70" stroke="#241710" stroke-width="6"/>${[0, 1, 2, 3].map(i => `<circle cx="${r1 - 68 + i * 19}" cy="${roof - 14}" r="8" fill="#ffe9a8" stroke="#241710" stroke-width="3"/>`).join("")}`,
      antennas: `<path d="M${r0 + 14} ${roof + 2}Q${r0 + 8} ${roof - mast / 2} ${r0 - 12} ${roof - mast}M${r0 + 34} ${roof + 2}Q${r0 + 30} ${roof - mast * .4} ${r0 + 14} ${roof - mast * .8}" fill="none" stroke="#241710" stroke-width="3"/>`,
      spare: `<rect x="${r0 - 4}" y="${roof - 25}" width="74" height="23" rx="8" fill="#1d1a18"/><path d="M${r0 + 14} ${roof - 25}v26M${r0 + 48} ${roof - 25}v26" stroke="#f36a21" stroke-width="5"/>`,
      stack: `<path d="M${r0 - 10} 190V${roof - 34}q0 -12 -14 -12" fill="none" stroke="#9aa0a3" stroke-width="11"/>`,
      bumper: `<path d="M${b.rear - 26} 184h40v34h-40z" fill="#4d4a47"/><path d="M${b.rear - 26} 196h40" stroke="#2c2a28" stroke-width="4"/>`,
      ram: `<path d="M${b.front - 6} 212h30V146l-14 -12M${b.front - 4} 176h28" fill="none" stroke="#3a3d40" stroke-width="9" stroke-linejoin="round"/>`,
    };
    const shell = `<g transform="translate(0 ${-rise[1]}) rotate(${tilt} ${fx} 214)">
      ${car.extras.includes("stack") ? parts.stack : ""}
      <path d="${b.shell}" fill="${car.paint}"/>
      <path d="M${b.rear} 200H${b.front}V214H${b.rear}Z" fill="#241710" opacity=".55"/>
      <path d="${b.glass}" fill="#22303a"/>
      <path d="M${b.rear + 2} 172h15v18h-15z" fill="#d8322a"/><path d="M${b.front - 24} 172h20v16h-20z" fill="#fff3c9"/>
      ${car.extras.filter(e => e !== "stack").map(e => parts[e]).join("")}</g>`;
    const all = shell + [wheel(rx, car.rear), wheel(fx, car.front)].join("");
    $("car").innerHTML = `
      <defs><filter id="flat"><feColorMatrix values="0 0 0 0 .1  0 0 0 0 .08  0 0 0 0 .07  0 0 0 .34 0"/></filter></defs>
      <path d="M-2000 236H3000M-2000 312H3000M-420 312L-250 236M60 312L112 236M540 312L474 236M1020 312L836 236M1500 312L1198 236" stroke="#b9b5ae" stroke-width="2"/>
      <g transform="translate(0 270) skewX(-52) scale(1 -.2) translate(0 -270)" filter="url(#flat)">${all}</g>
      <g class="drop">${all}</g>`;
  }

  function describe(car) {
    const w = words[document.documentElement.lang] || words.en;
    const rest = [car.front === car.rear ? w[car.front] : w.mixed(w[car.front], w[car.rear]), ...car.extras.map(e => w[e])];
    const last = rest.pop();
    $("parts").textContent = w.list(w[car.body], rest.length ? rest.join(", ") + w.and + last : last);
  }

  let car;
  function show(seed) {
    seed = (seed || "").toUpperCase().replace(/[^A-Z0-9]/g, "").slice(0, 8) || "RAPOSA";
    $("seed").value = seed;
    car = build(seed, Number($("level").value));
    draw(car);
    describe(car);
  }
  const letters = "ABCDEFGHJKLMNPRSTUVWXYZ";
  const random = n => Math.floor(Math.random() * n);
  const newSeed = () => Array.from({ length: 3 }, () => letters[random(letters.length)]).join("") + String(random(10000)).padStart(4, "0");

  $("go").addEventListener("click", () => show(newSeed()));
  $("level").addEventListener("input", () => show($("seed").value));
  $("plate").addEventListener("submit", event => { event.preventDefault(); show($("seed").value); });
  $("seed").addEventListener("change", () => show($("seed").value));

  function language(lang) {
    document.documentElement.lang = lang;
    document.title = "Soturine's Chaos Randomizer " + (lang === "pt" ? "para" : "for") + " BeamNG.drive";
  }
  $("lang").addEventListener("click", () => {
    language(document.documentElement.lang === "pt" ? "en" : "pt");
    describe(car);
  });
  const address = new URLSearchParams(location.search);
  language((address.get("lang") || navigator.language || "en").toLowerCase().startsWith("pt") ? "pt" : "en");
  show(address.get("seed"));
})();
