// Démonstrations de la page. Aucune donnée ne sort d'ici.
const $ = (id) => document.getElementById(id);

// ---- Verre : les bords des petits éléments dévient le fond, comme une lentille.
// Seuls les navigateurs Chromium savent appliquer un filtre SVG au fond. Ailleurs, le flou du CSS reste en place.
if (navigator.userAgentData?.brands.some((b) => b.brand === "Chromium")) {
  const NS = "http://www.w3.org/2000/svg", svg = document.createElementNS(NS, "svg");
  svg.setAttribute("width", 0); svg.setAttribute("height", 0); svg.setAttribute("aria-hidden", "true"); svg.style.position = "absolute";
  document.body.append(svg);
  // Carte de déplacement : rouge = décalage horizontal, vert = vertical, 128 = aucun.
  const lensMap = (w, h, radius, depth) => {
    const canvas = Object.assign(document.createElement("canvas"), { width: w, height: h }), ctx = canvas.getContext("2d");
    const image = ctx.createImageData(w, h), cx = w / 2, cy = h / 2;
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
      const dx = x + .5 - cx, dy = y + .5 - cy, qx = Math.abs(dx) - cx + radius, qy = Math.abs(dy) - cy + radius;
      const mx = Math.max(qx, 0), my = Math.max(qy, 0), length = Math.hypot(mx, my);
      const inside = radius - length - Math.min(Math.max(qx, qy), 0);
      const k = Math.max(0, 1 - Math.max(inside, 0) / depth) ** 2;
      const nx = length ? mx / length : +(qx > qy), ny = length ? my / length : +(qy >= qx), i = (y * w + x) * 4;
      image.data[i] = 128 - Math.sign(dx) * nx * k * 127;
      image.data[i + 1] = 128 - Math.sign(dy) * ny * k * 127;
      image.data[i + 2] = 128; image.data[i + 3] = 255;
    }
    ctx.putImageData(image, 0, 0);
    return canvas.toDataURL();
  };
  document.querySelectorAll(".lens").forEach((element, index) => {
    new ResizeObserver(() => {
      const w = Math.round(element.offsetWidth), h = Math.round(element.offsetHeight);
      if (!w || !h) return;
      const id = `lens-${index}`, radius = Math.min(parseFloat(getComputedStyle(element).borderTopLeftRadius) || 0, h / 2);
      document.getElementById(id)?.remove();
      const filter = document.createElementNS(NS, "filter");
      filter.id = id;
      for (const [k, v] of Object.entries({ x: 0, y: 0, width: w, height: h, filterUnits: "userSpaceOnUse", primitiveUnits: "userSpaceOnUse", "color-interpolation-filters": "sRGB" })) filter.setAttribute(k, v);
      filter.innerHTML = `<feImage href="${lensMap(w, h, radius, h * .42)}" x="0" y="0" width="${w}" height="${h}" result="map"/>
        <feGaussianBlur in="SourceGraphic" stdDeviation="2.5" result="soft"/>
        <feDisplacementMap in="soft" in2="map" scale="${h * .9}" xChannelSelector="R" yChannelSelector="G"/>`;
      svg.append(filter);
      element.style.backdropFilter = `url(#${id}) saturate(1.5) brightness(1.12)`;
    }).observe(element);
  });
}

// ---- Couleurs du code. Le texte passe par textContent : rien n'est interprété comme du HTML.
const paint = (element, text) => {
  element.replaceChildren();
  let end = 0;
  for (const m of text.matchAll(/("(?:\\.|[^"\\\n])*")(\s*:)?|\b(true|false|null|const|await|import|export|interface|from|new)\b|(?<![\w.-])\d+(?:\.\d+)?(?![\w.-])/g)) {
    element.append(text.slice(end, m.index));
    const token = m[1] ?? m[0];
    element.append(Object.assign(document.createElement("span"), { className: m[2] ? "k" : m[1] ? "s" : m[3] ? "w" : "n", textContent: token }));
    end = m.index + token.length;
  }
  element.append(text.slice(end));
  element.scrollTop = 0;
};
const press = (group, chosen) => { for (const b of group) b.setAttribute("aria-pressed", b === chosen); };

// ---- Transformer avant de coller
{
  const list = $("transforms"), tabs = CLIPS.map(([name, text, options]) => {
    const tab = Object.assign(document.createElement("button"), { type: "button", textContent: name });
    tab.onclick = () => {
      press(tabs, tab);
      paint($("source"), text);
      list.querySelectorAll("label").forEach((label) => label.remove());
      options.forEach(([label, result], index) => {
        const row = document.createElement("label"), radio = Object.assign(document.createElement("input"), { type: "radio", name: "transform", checked: !index });
        radio.onchange = () => paint($("output"), result);
        row.append(radio, label);
        list.append(row);
      });
      paint($("output"), options[0][1]);
    };
    return tab;
  });
  $("clips").append(...tabs);
  tabs[0].click();
}

// ---- Collage en série
{
  const fields = [...$("form").querySelectorAll("input")];
  let position = 0;
  const show = () => {
    const left = fields.length - position;
    fields.forEach((field, i) => { field.value = i < position ? field.dataset.value : ""; field.classList.toggle("pasted", i < position); field.classList.toggle("now", i === position - 1); });
    $("left").textContent = left > 1 ? `${left} valeurs à coller` : left ? "1 valeur à coller" : "Série terminée";
    $("next-label").textContent = left ? "Coller la suivante" : "Recommencer";
  };
  $("next").onclick = () => { position = position === fields.length ? 0 : position + 1; show(); };
}

// ---- Outils
{
  const buttons = [], list = $("tool-list"), card = $("tool");
  const make = (tag, text) => Object.assign(document.createElement(tag), { textContent: text });
  const block = (title, text) => { const pre = make("pre", ""); pre.tabIndex = 0; paint(pre, text); return [make("h4", title), pre]; };
  let category, row;
  for (const [group, id, name, summary, input, output] of TOOLS) {
    if (group !== category) { category = group; row = document.createElement("div"); list.append(make("h3", group), row); }
    const button = Object.assign(make("button", name), { type: "button" });
    button.onclick = () => {
      press(buttons, button);
      card.replaceChildren(make("h3", name), make("p", summary));
      if (input) card.append(...block("Entrée", input));
      if (id === "qr") card.append(make("h4", "Résultat"), Object.assign(new Image(), { src: "qr.png", width: 190, height: 190, alt: `QR code de ${input}` }));
      else card.append(...block(input ? "Résultat" : "Exemple de résultat", output));
    };
    // Sur un petit écran, la fiche est sous la liste.
    button.addEventListener("click", (event) => { if (event.isTrusted && innerWidth <= 860) card.scrollIntoView({ block: "start" }); });
    buttons.push(button); row.append(button);
  }
  buttons.find((b) => b.textContent === "JSON → Types").click();
}
