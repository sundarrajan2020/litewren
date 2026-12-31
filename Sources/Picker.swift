/// Runs in an isolated content world, so pages cannot see it or call it.
enum PickerScript {
    static let script = #"""
(() => {
  if (window.__litewren) return;
  let rules = [], sheet = null, shield = null, box = null, tag = null, current = null, point = null, expanded = false, queued = false, serial = 0;
  const leaving = new Map();
  const post = m => webkit.messageHandlers.litewren.postMessage(m);
  const active = () => rules.filter(r => !r.path || r.path === location.pathname);

  const calm = matchMedia('(prefers-reduced-motion: reduce)');
  const spring = 'cubic-bezier(.22,1.12,.36,1)';

  // Lets what is left glide into the gap instead of jumping.
  function glide(el, change) {
    if (calm.matches) return change();
    const moved = [];
    for (let n = el, d = 0; n && n !== document.documentElement && d < 5; n = n.parentElement, d++)
      for (let s = n.nextElementSibling; s && moved.length < 60; s = s.nextElementSibling) {
        const r = s.getBoundingClientRect();
        if (s !== shield && r.height && r.top < innerHeight * 2 && r.bottom > -innerHeight) moved.push([s, r.left, r.top]);
      }
    change();
    const shift = new Map();
    for (const [s, x, y] of moved) { const r = s.getBoundingClientRect(); shift.set(s, [x - r.left, y - r.top]); }
    for (const [s, [dx, dy]] of shift) {
      // A parent that moves already carries its children.
      let p = s.parentElement; while (p && !shift.has(p)) p = p.parentElement;
      const [px, py] = p ? shift.get(p) : [0, 0], x = dx - px, y = dy - py;
      if (Math.abs(x) + Math.abs(y) > 1) s.animate([{ transform: `translate(${x}px,${y}px)` }, { transform: 'none' }], { duration: 420, easing: 'cubic-bezier(.22,1,.36,1)', composite: 'add' });
    }
  }

  // Called by the app, whose list is the truth. Anything it no longer lists stops leaving.
  function apply(next) {
    for (const [id, l] of leaving) if (!next.some(n => n.selector === l.rule.selector)) { leaving.delete(id); l.restore(); }
    set(next);
  }

  function set(next) {
    const back = rules.filter(r => !next.some(n => n.selector === r.selector));
    rules = next;
    if (!sheet) sheet = new CSSStyleSheet();
    if (!document.adoptedStyleSheets.includes(sheet))
      document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
    sheet.replaceSync(active().map(r => r.selector + '{display:none!important}').join('\n'));
    for (const r of back) try {
      document.querySelector(r.selector)?.animate([{ opacity: 0, transform: 'scale(.95)' }, { opacity: 1, transform: 'scale(1)' }], { duration: calm.matches ? 0 : 380, easing: spring });
    } catch {}
  }

  // IDs and unique classes are remembered site-wide. A positional selector could
  // match something unrelated on another page, so it only applies to this path.
  function describe(el) {
    const one = s => { try { return document.querySelectorAll(s).length === 1; } catch { return false; } };
    if (el.id && !/\d{3,}/.test(el.id) && one('#' + CSS.escape(el.id))) return { selector: '#' + CSS.escape(el.id) };
    if (el.classList.length) {
      const s = CSS.escape(el.localName) + [...el.classList].map(c => '.' + CSS.escape(c)).join('');
      if (one(s)) return { selector: s };
    }
    const parts = [];
    for (let n = el; n && n !== document.body; n = n.parentElement) {
      let i = 1;
      for (let s = n.previousElementSibling; s; s = s.previousElementSibling) if (s.localName === n.localName) i++;
      parts.unshift(CSS.escape(n.localName) + ':nth-of-type(' + i + ')');
    }
    return { selector: 'body > ' + parts.join(' > '), path: location.pathname };
  }

  const usable = el => el && el !== document.body && el !== document.documentElement && el !== shield && document.body.contains(el);

  function under(x, y) {
    shield.style.pointerEvents = 'none';
    let el = document.elementFromPoint(x, y);
    shield.style.pointerEvents = 'auto';
    if (!usable(el)) return null;
    for (const l of leaving.values()) if (l.el.contains(el)) return null;
    // Prefer the outermost wrapper of practically the same size.
    for (let p = el.parentElement; usable(p); p = p.parentElement) {
      const a = el.getBoundingClientRect(), b = p.getBoundingClientRect();
      if (Math.abs(a.width - b.width) > 8 || Math.abs(a.height - b.height) > 8) break;
      el = p;
    }
    return el;
  }

  function outline(el) {
    const fresh = !current;
    current = el;
    if (!box) return;
    if (!el) { box.style.opacity = 0; return; }
    const r = el.getBoundingClientRect();
    // Appear in place, then glide from item to item.
    if (fresh) box.style.transitionProperty = 'opacity';
    Object.assign(box.style, { opacity: 1, left: r.left - 4 + 'px', top: r.top - 4 + 'px', width: r.width + 8 + 'px', height: r.height + 8 + 'px' });
    tag.style.top = r.top > 40 ? '-32px' : '6px';
    if (fresh) { box.offsetWidth; box.style.transitionProperty = 'opacity,left,top,width,height'; }
  }

  // At most one lookup per frame, however fast the pointer moves.
  function track() {
    if (queued) return;
    queued = true;
    requestAnimationFrame(() => { queued = false; if (shield && point && !expanded) { const el = under(...point); outline(el); } });
  }

  function hide() {
    const el = current;
    if (!el) return;
    const rule = describe(el), id = ++serial, r = el.getBoundingClientRect();
    current = null;
    box.style.transitionProperty = 'none'; box.style.opacity = 0;
    const x = Math.max(r.left, 0), y = Math.max(r.top, 0), w = Math.min(r.right, innerWidth) - x, h = Math.min(r.bottom, innerHeight) - y;
    const cell = Math.max(2.5, Math.sqrt(w * h / 6500)), cols = Math.ceil(w / cell), rows = Math.ceil(h / cell);
    const old = ['mask-image', '-webkit-mask-image', 'pointer-events'].map(p => [p, el.style.getPropertyValue(p), el.style.getPropertyPriority(p)]);
    const l = { el, rule, x, y, w, h, cols, rows, begun: false,
      restore() { l.over = true; l.canvas?.remove(); el.getAnimations().forEach(a => { if (a.id === 'litewren') a.cancel(); }); old.forEach(([p, v, i]) => v ? el.style.setProperty(p, v, i) : el.style.removeProperty(p)); } };
    leaving.set(id, l);
    const dusty = !calm.matches && w > 4 && h > 4;
    post({ type: 'hide', selector: rule.selector, path: rule.path || '', ...(dusty ? { id: '' + id, x: '' + x, y: '' + y, w: '' + w, h: '' + h, cols: '' + cols, rows: '' + rows } : {}) });
    // If the picture of the item does not arrive, simply fade.
    setTimeout(() => {
      if (l.begun || l.over) return;
      l.begun = true;
      el.animate([{ opacity: 1 }, { opacity: 0 }], { duration: 260, easing: 'ease-in', fill: 'forwards', id: 'litewren' });
      finish(id, 250);
    }, dusty ? 450 : 0);
  }

  // Timers, not animation events, so hiding completes even while the page is not being drawn.
  function finish(id, after) {
    setTimeout(() => {
      const l = leaving.get(id);
      if (!l) return;
      leaving.delete(id);
      glide(l.el, () => { if (!rules.some(r => r.selector === l.rule.selector)) set([...rules, l.rule]); });
      // Pick up whatever has moved under the pointer.
      setTimeout(track, 430);
      const canvas = l.canvas; l.canvas = null; l.restore();
      if (canvas) setTimeout(() => canvas.remove(), 900);
    }, after);
  }

  // Sweeps across the item, turning it into dust of its own colours.
  function dust(id, data) {
    const l = leaving.get(id);
    if (!l || l.begun) return;
    l.begun = true;
    const { el, x, y, w, h, cols, rows } = l, px = Uint8Array.from(atob(data), c => c.charCodeAt(0));
    const SWEEP = 620, LIFE = 760, margin = 140, scale = Math.min(devicePixelRatio || 1, 2);
    const canvas = l.canvas = document.createElement('canvas'), g = canvas.getContext('2d');
    canvas.width = (w + margin * 2) * scale; canvas.height = (h + margin * 2) * scale;
    canvas.style.cssText = `all:initial;position:fixed;pointer-events:none;z-index:2147483646;left:${x - margin}px;top:${y - margin}px;width:${w + margin * 2}px;height:${h + margin * 2}px`;
    document.documentElement.insertBefore(canvas, shield && shield.parentNode === document.documentElement ? shield : null);
    const cw = w / cols, ch = h / rows, grains = [];
    for (let j = 0; j < rows; j++) for (let i = 0; i < cols; i++) {
      const o = (j * cols + i) * 4, a = px[o + 3];
      if (a < 24) continue;
      const wave = Math.sin(j * .21 + i * .07) * .5 + Math.sin(j * .083) * .5;
      grains.push({ x: i * cw, y: j * ch, c: `rgb(${px[o]},${px[o + 1]},${px[o + 2]})`, at: (i / cols * .86 + Math.random() * .1 + wave * .02) * SWEEP,
        vx: 26 + Math.random() * 64, vy: -(14 + Math.random() * 62) + wave * 16, turn: Math.random() * 6.28, s: .8 + Math.random() * .5, life: LIFE * (.55 + Math.random() * .45) });
    }
    const box = el.getBoundingClientRect(), from = x - box.left, sx = scrollX, sy = scrollY, start = performance.now();
    el.style.setProperty('pointer-events', 'none', 'important');
    const mask = v => { for (const p of ['-webkit-mask-image', 'mask-image']) el.style.setProperty(p, v, 'important'); };
    function frame(now) {
      const t = now - start;
      if (l.over && !canvas.isConnected) return;
      if (!l.over) {
        const edge = from + (t / SWEEP) * (w + 40) - 40;
        mask(`linear-gradient(90deg,transparent ${edge}px,#000 ${edge + 40}px)`);
      }
      g.setTransform(scale, 0, 0, scale, 0, 0);
      g.clearRect(0, 0, w + margin * 2, h + margin * 2);
      g.translate(margin + sx - scrollX, margin + sy - scrollY);
      for (const p of grains) {
        const k = (t - p.at) / p.life;
        if (k <= 0 || k >= 1) continue;
        const e = 1 - (1 - k) * (1 - k), size = Math.max(cw, ch) * p.s * (1 - k * .75);
        g.globalAlpha = (1 - k) * (1 - k * .4) * Math.min(k * 9, 1);
        g.fillStyle = p.c;
        g.beginPath();
        g.arc(p.x + p.vx * e + Math.sin(p.turn + k * 5) * 7 * k + cw / 2, p.y + p.vy * e + Math.cos(p.turn + k * 4) * 6 * k + ch / 2, size / 1.7, 0, 6.3);
        g.fill();
      }
      if (t < SWEEP + LIFE) requestAnimationFrame(frame); else canvas.remove();
    }
    mask('linear-gradient(#000,#000)');
    requestAnimationFrame(frame);
    finish(id, SWEEP);
  }

  function key(e) {
    if (e.key === 'Escape') { e.preventDefault(); e.stopImmediatePropagation(); stop(); post({ type: 'done' }); }
    if (e.key === 'ArrowUp' && current && usable(current.parentElement)) { e.preventDefault(); e.stopImmediatePropagation(); expanded = true; outline(current.parentElement); }
  }

  function start() {
    if (shield) return;
    shield = document.createElement('div');
    shield.style.cssText = 'all:initial;position:fixed;inset:0;z-index:2147483647;cursor:pointer';
    const ease = calm.matches ? 'step-start' : 'cubic-bezier(.22,1,.36,1)';
    box = document.createElement('div');
    box.style.cssText = `all:initial;position:absolute;opacity:0;box-sizing:border-box;border:2px solid #0a84ff;border-radius:12px;background:#0a84ff24;pointer-events:none;transition:left .22s ${ease},top .22s ${ease},width .22s ${ease},height .22s ${ease},opacity .16s ease-out`;
    tag = document.createElement('div');
    tag.textContent = 'Hide';
    tag.style.cssText = 'all:initial;position:absolute;right:0;background:#0071eb;color:#fff;border-radius:99px;padding:5px 12px;font:600 12px -apple-system;white-space:nowrap';
    box.append(tag); shield.append(box); document.documentElement.append(shield);
    shield.addEventListener('mousemove', e => { point = [e.clientX, e.clientY]; expanded = false; track(); });
    shield.addEventListener('mouseleave', () => { point = null; outline(null); });
    window.addEventListener('scroll', track, { passive: true, capture: true });
    shield.addEventListener('click', e => { e.preventDefault(); e.stopPropagation(); if (!expanded) current = under(e.clientX, e.clientY); expanded = false; hide(); });
    window.addEventListener('keydown', key, true);
  }

  function stop() {
    if (!shield) return;
    shield.remove(); shield = box = tag = current = point = null; expanded = false;
    window.removeEventListener('scroll', track, true);
    window.removeEventListener('keydown', key, true);
  }

  window.__litewren = { apply, start, stop, dust };
})();
"""#
}
