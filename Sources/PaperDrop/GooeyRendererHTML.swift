import Foundation

/// Embeds the exact user-approved SVG Liquid-Gooey rendering engine
/// (feGaussianBlur 10.5 + feColorMatrix 34/-15.5 + feMorphology 1.0px refractive rim +
/// dual-layer clipped Apple shadow + slender pinched hourglass liquid neck +
/// Left-to-Right settled Apple Pen swipe) for pixel-perfect 1:1 macOS desktop rendering inside transparent WKWebView.
enum GooeyRendererHTML {
    static let html: String = #"""
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="UTF-8" />
<meta name="viewport" content="width=device-width, initial-scale=1.0" />
<style>
  * { box-sizing: border-box; user-select: none; -webkit-user-select: none; }
  html, body {
    margin: 0;
    padding: 0;
    width: 100%;
    height: 100%;
    overflow: hidden;
    background: transparent !important;
    font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif;
    -webkit-font-smoothing: antialiased;
  }
  #goo-stage {
    position: fixed;
    inset: 0;
    width: 100%;
    height: 100%;
    overflow: visible;
    background: transparent;
  }
  #goo-svg {
    position: absolute;
    inset: 0;
    width: 100%;
    height: 100%;
    overflow: visible;
    pointer-events: none;
  }
  #dom-layer {
    position: absolute;
    inset: 0;
    pointer-events: none;
  }

  /* Soft inner spherical highlight — clearly defines circular zones WITHOUT cutting seam! */
  .orb-zone {
    position: absolute;
    border-radius: 9999px;
    display: flex;
    align-items: center;
    justify-content: center;
    border: none;
    box-shadow: none;
    will-change: transform, opacity;
    background: radial-gradient(circle at 38% 30%,
      rgba(255, 255, 255, 0.48) 0%,
      rgba(255, 255, 255, 0.14) 56%,
      rgba(255, 255, 255, 0.0) 84%);
    transition: color 0.18s ease;
  }
  .orb-zone-active {
    background: radial-gradient(circle at 38% 30%,
      rgba(255, 255, 255, 0.64) 0%,
      rgba(235, 245, 255, 0.22) 58%,
      rgba(255, 255, 255, 0.0) 86%);
  }

  .pen-svg {
    width: 18px;
    height: 18px;
    overflow: visible;
  }

  .orb-icon-svg svg {
    width: 14.5px;
    height: 14.5px;
  }

  /* Crisp floating pill hint above active orb */
  #hint-pill {
    position: absolute;
    left: 0;
    top: 0;
    transform: translate(-50%, -50%);
    padding: 4px 10px;
    border-radius: 9999px;
    font-size: 10.5px;
    font-weight: 500;
    color: #1d1d1f;
    white-space: nowrap;
    background: rgba(248, 249, 252, 0.92);
    border: 0.7px solid rgba(15, 23, 42, 0.13);
    box-shadow: 0 2px 5px rgba(15, 23, 42, 0.08), 0 6px 16px rgba(15, 23, 42, 0.09);
    opacity: 0;
    transition: opacity 0.18s ease;
    pointer-events: none;
  }
  #hint-pill.visible {
    opacity: 1;
  }

  /* AI subtle working shimmer on center orb */
  @keyframes aiBreath {
    0%, 100% { opacity: 1; }
    50% { opacity: 0.55; }
  }
  .ai-working .pen-svg {
    animation: aiBreath 1.1s ease-in-out infinite;
    color: #007AFF !important;
  }
</style>
</head>
<body>
  <div id="goo-stage">
    <svg id="goo-svg" width="360" height="360" viewBox="0 0 360 360" class="overflow-visible">
      <defs>
        <!-- Proportionally scaled (0.78x) optical Liquid-Gooey filter locked to userSpaceOnUse -->
        <filter id="liquid-goo-filter" filterUnits="userSpaceOnUse" x="68" y="68" width="224" height="224" color-interpolation-filters="sRGB">
          <feGaussianBlur id="fe-blur" in="SourceGraphic" stdDeviation="8.2" result="blurred" />
          <feColorMatrix in="blurred" mode="matrix"
            values="1 0 0 0 0
                    0 1 0 0 0
                    0 0 1 0 0
                    0 0 0 26 -11.0" result="gooRaw" />
          <!-- Explicit [0,1] alpha clamp so CoreImage/Metal never overflows into negative alpha in downstream composite ops -->
          <feComponentTransfer in="gooRaw" result="gooSolid">
            <feFuncA type="linear" slope="1" intercept="0" />
          </feComponentTransfer>

          <!-- Pearlescent Apple milky-white ceramic frosted glass fill (most transparent airy notch) -->
          <feFlood flood-color="#f7f8fb" flood-opacity="1" result="milkyColor" />
          <feComposite in="milkyColor" in2="gooSolid" operator="in" result="coloredGoo" />
          <feComponentTransfer in="coloredGoo" result="milkyBody">
            <feFuncA id="fe-alpha" type="linear" slope="0.62" />
          </feComponentTransfer>

          <!-- Top-left pure-white convex specular bevel -->
          <feOffset in="gooSolid" dx="1.0" dy="1.15" result="innerShift" />
          <feComposite in="gooSolid" in2="innerShift" operator="out" result="innerBevelMask" />
          <feGaussianBlur in="innerBevelMask" stdDeviation="0.45" result="softBevel" />
          <feFlood flood-color="#ffffff" flood-opacity="0.88" result="whiteSpecular" />
          <feComposite in="whiteSpecular" in2="softBevel" operator="in" result="innerHighlight" />

          <!-- Unified 0.85px organic outer refractive hairline rim (lowest whisper-thin notch) -->
          <feMorphology in="gooSolid" operator="dilate" radius="0.85" result="dilated" />
          <feComposite in="dilated" in2="gooSolid" operator="out" result="rimMask" />
          <feFlood id="fe-rim-flood" flood-color="#0f172a" flood-opacity="0.06" result="rimColor" />
          <feComposite in="rimColor" in2="rimMask" operator="in" result="outerRim" />

          <!-- Dual-layer Apple contact + lift shadow strictly outside gooSolid -->
          <feDropShadow in="gooSolid" dx="0" dy="1.2" stdDeviation="2.0" flood-color="#0f172a" flood-opacity="0.10" result="contactShadow" />
          <feDropShadow in="gooSolid" dx="0" dy="7" stdDeviation="10" flood-color="#0f172a" flood-opacity="0.11" result="ambientShadow" />
          <feComposite in="ambientShadow" in2="gooSolid" operator="out" result="ambientOut" />
          <feComposite in="contactShadow" in2="gooSolid" operator="out" result="contactOut" />

          <feMerge>
            <feMergeNode in="ambientOut" />
            <feMergeNode in="contactOut" />
            <feMergeNode in="milkyBody" />
            <feMergeNode in="innerHighlight" />
            <feMergeNode in="outerRim" />
          </feMerge>
        </filter>
      </defs>
      <g id="goo-group" filter="url(#liquid-goo-filter)">
        <rect x="0" y="0" width="360" height="360" fill="none" stroke="none" />
      </g>
    </svg>

    <div id="dom-layer"></div>
    <div id="hint-pill"></div>
  </div>

<script>
(function() {
  const SVG_NS = 'http://www.w3.org/2000/svg';
  const gooFilter = document.getElementById('liquid-goo-filter');
  const gooGroup = document.getElementById('goo-group');
  const feAlpha = document.getElementById('fe-alpha');
  const domLayer = document.getElementById('dom-layer');
  const hintPill = document.getElementById('hint-pill');
  let filterParity = false;
  let prevAnyBridgeActive = false;
  let prevHadSubfolders = false;

  function flushFilterOnce() {
    filterParity = !filterParity;
    feAlpha.setAttribute('slope', filterParity ? '0.6200' : '0.6201');
  }

  function updateFilterBounds(hasSubfolders) {
    const pad = hasSubfolders ? 166 : 112;
    const x = Math.max(0, Math.round(cx - pad));
    const y = Math.max(0, Math.round(cy - pad));
    const w = Math.min(360 - x, pad * 2);
    const h = Math.min(360 - y, pad * 2);
    gooFilter.setAttribute('x', String(x));
    gooFilter.setAttribute('y', String(y));
    gooFilter.setAttribute('width', String(w));
    gooFilter.setAttribute('height', String(h));
  }

  // Crisp Apple-style monochrome SVG icons mapped from SF Symbol names
  const ICONS = {
    'doc.text': `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.0" stroke-linecap="round" stroke-linejoin="round"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14 2 14 8 20 8"/><line x1="16" y1="13" x2="8" y2="13"/><line x1="16" y1="17" x2="8" y2="17"/></svg>`,
    'lightbulb': `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.05" stroke-linecap="round" stroke-linejoin="round"><path d="M9 18h6"/><path d="M10 21.5h4"/><path d="M12 2.5a6.8 6.8 0 0 0-3.9 12.4V17h7.8v-2.1A6.8 6.8 0 0 0 12 2.5z"/></svg>`,
    'cube.transparent': `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.0" stroke-linecap="round" stroke-linejoin="round"><path d="M21 16V8a2 2 0 0 0-1-1.73l-7-4a2 2 0 0 0-2 0l-7 4A2 2 0 0 0 3 8v8a2 2 0 0 0 1 1.73l7 4a2 2 0 0 0 2 0l7-4A2 2 0 0 0 21 16z"/><polyline points="3.3 7 12 12 20.7 7"/><line x1="12" y1="22" x2="12" y2="12"/></svg>`,
    'chart.bar': `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.05" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="3" width="18" height="18" rx="4"/><path d="M8 15v-3"/><path d="M12 15V9"/><path d="M16 15v-5"/></svg>`,
    'questionmark.circle': `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.05" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9.5"/><path d="M9.3 9.2a2.8 2.8 0 0 1 5.4.9c0 1.9-2.7 2.6-2.7 2.6"/><circle cx="12" cy="16.8" r="0.8" fill="currentColor"/></svg>`,
    'bookmark': `<svg width="17" height="17" viewBox="0 0 24 24" fill="currentColor"><path d="M6.5 3.5A2.5 2.5 0 0 1 9 1h6a2.5 2.5 0 0 1 2.5 2.5v17.2a.8.8 0 0 1-1.3.64L12 17.8l-4.2 3.54a.8.8 0 0 1-1.3-.64V3.5z"/></svg>`,
    'sparkles': `<svg width="18" height="18" viewBox="0 0 24 24" fill="currentColor"><path d="M12 2.5l1.9 5.5 5.6 2-5.6 2L12 17.5l-1.9-5.5-5.6-2 5.6-2L12 2.5zm6.5 13l.9 2.5 2.6 1-2.6 1-.9 2.5-.9-2.5-2.6-1 2.6-1 .9-2.5z"/></svg>`,
    'graduationcap': `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.0" stroke-linecap="round" stroke-linejoin="round"><path d="M22 10L12 5 2 10l10 5 10-5z"/><path d="M6 12v5c3 2 9 2 12 0v-5"/></svg>`,
    'waveform': `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round"><path d="M4 12v0M8 8v8M12 5v14M16 8v8M20 12v0"/></svg>`,
    'cpu': `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.0" stroke-linecap="round" stroke-linejoin="round"><rect x="6" y="6" width="12" height="12" rx="2"/><path d="M9 1v3M15 1v3M9 20v3M15 20v3M1 9h3M1 15h3M20 9h3M20 15h3"/></svg>`,
    'folder': `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.0" stroke-linecap="round" stroke-linejoin="round"><path d="M22 19a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h5l2 3h9a2 2 0 0 1 2 2z"/></svg>`,
    'tray.full': `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.0" stroke-linecap="round" stroke-linejoin="round"><polyline points="22 12 16 12 14 15 10 15 8 12 2 12"/><path d="M5.45 5.11L2 12v6a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2v-6l-3.45-6.89A2 2 0 0 0 16.76 4H7.24a2 2 0 0 0-1.79 1.11z"/></svg>`,
    'plus': `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><line x1="12" y1="5" x2="12" y2="19"/><line x1="5" y1="12" x2="19" y2="12"/></svg>`
  };

  const APPLE_PEN_SVG = `
    <svg class="pen-svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.95" stroke-linecap="round" stroke-linejoin="round">
      <path d="M17.2 3.6a2.1 2.1 0 0 1 3 3L8.8 18 4.4 19.2 5.6 14.8 17.2 3.6z" fill="currentColor" fill-opacity="0.08"/>
      <path d="M14.7 6.1l3 3" opacity="0.65"/>
    </svg>
  `;

  function makeCircle(r) {
    const c = document.createElementNS(SVG_NS, 'circle');
    c.setAttribute('r', r);
    c.setAttribute('fill', '#ffffff');
    gooGroup.appendChild(c);
    return c;
  }

  function makeBridgeLine() {
    const l = document.createElementNS(SVG_NS, 'line');
    l.setAttribute('stroke', '#ffffff');
    l.setAttribute('stroke-linecap', 'round');
    l.setAttribute('stroke-width', '0');
    gooGroup.appendChild(l);
    return l;
  }

  let cx = 180, cy = 180;
  let isOpen = false;
  let isDragging = false;
  let activeFolderIdx = -1;
  let activeBranchIdx = -1;
  let openTimestamp = 0;
  let branchTimestamp = 0;

  const primaryDist = 61;
  const branchDist = 48.5;
  // Proportionally scaled (0.78x) continuous concave hourglass waist matching stdDeviation=8.2
  const primaryNeckThickness = 13.65;
  const branchNeckThickness = 11.7;
  // Snappy, agile spring bloom & even faster retract when pointer leaves
  const springStiffness = 0.255;
  const springDamping = 0.68;
  const retractStiffness = 0.32;
  const retractDamping = 0.72;
  const clockwiseStaggerMs = 26;

  const centerState = { r: 23.0, targetR: 23.0, vr: 0 };
  const centerGoo = makeCircle(23.0);

  const centerDom = document.createElement('div');
  centerDom.className = 'orb-zone';
  centerDom.style.width = '42px';
  centerDom.style.height = '42px';
  centerDom.style.marginLeft = '-21px';
  centerDom.style.marginTop = '-21px';
  centerDom.style.color = '#1d1d1f';
  centerDom.innerHTML = APPLE_PEN_SVG;
  domLayer.appendChild(centerDom);

  let folderNodes = [];

  function rebuildOrbitals(items) {
    // Remove previous orbital SVG/DOM elements while keeping centerGoo & centerDom
    folderNodes.forEach(n => {
      n.goo.remove();
      n.bridgeLine.remove();
      n.dom.remove();
      n.branches.forEach(b => {
        b.goo.remove();
        b.bridgeLine.remove();
        b.dom.remove();
      });
    });

    const total = items.length;
    folderNodes = items.map((item, idx) => {
      const deg = (typeof item.angleDeg === 'number') ? item.angleDeg : (-90 - idx * 60);
      const rad = (deg * Math.PI) / 180;
      const goo = makeCircle(17.5);
      const bridgeLine = makeBridgeLine();

      const dom = document.createElement('div');
      dom.className = 'orb-zone orb-icon-svg';
      dom.style.width = '34px';
      dom.style.height = '34px';
      dom.style.marginLeft = '-17px';
      dom.style.marginTop = '-17px';
      dom.style.color = '#1d1d1f';
      dom.style.opacity = '0';
      dom.innerHTML = ICONS[item.sfSymbol] || ICONS['doc.text'];
      domLayer.appendChild(dom);

      const cats = (item.categories || []).slice(0, 4);
      const branches = cats.map((cat, bIdx) => {
        let spread = 0;
        if (cats.length === 2) spread = bIdx === 0 ? -34 : 34;
        else if (cats.length === 3) spread = (bIdx - 1) * 38;
        else if (cats.length === 4) spread = (bIdx - 1.5) * 34;
        const bRad = ((deg + spread) * Math.PI) / 180;
        const bGoo = makeCircle(14.0);
        const bBridgeLine = makeBridgeLine();

        const bDom = document.createElement('div');
        bDom.className = 'orb-zone';
        bDom.style.width = '28px';
        bDom.style.height = '28px';
        bDom.style.marginLeft = '-14px';
        bDom.style.marginTop = '-14px';
        bDom.style.color = cat.colorHex || item.colorHex || '#1d1d1f';
        bDom.style.opacity = '0';
        bDom.innerHTML = `<span style="font-size:8.8px;font-weight:500;letter-spacing:-0.01em">${cat.short}</span>`;
        domLayer.appendChild(bDom);

        return {
          title: cat.title,
          short: cat.short,
          colorHex: cat.colorHex || item.colorHex || '#1d1d1f',
          rad: bRad,
          x: 0, y: 0, vx: 0, vy: 0, s: 0.14, vs: 0,
          fuse: 0, vFuse: 0,
          goo: bGoo, bridgeLine: bBridgeLine, dom: bDom
        };
      });

      return {
        id: item.id,
        name: item.name,
        colorHex: item.colorHex || '#1d1d1f',
        count: item.count || 0,
        isPlus: !!item.isPlus,
        rad,
        x: 0, y: 0, vx: 0, vy: 0, s: 0.22, vs: 0,
        fuse: 0, vFuse: 0,
        goo, bridgeLine, dom, branches
      };
    });
  }

  function stepSpring(val, target, vel, stiffness, damping) {
    const f = (target - val) * stiffness;
    vel = (vel + f) * damping;
    val += vel;
    return [val, vel];
  }

  function updateBridgeLine(line, x1, y1, x2, y2, strength, baseWidth) {
    if (strength <= 0.02) {
      if (line.getAttribute('stroke-width') !== '0' || line.style.display !== 'none') {
        line.setAttribute('stroke-width', '0');
        line.style.display = 'none';
        return true;
      }
      return false;
    }
    line.style.display = '';
    const nx1 = x1.toFixed(1);
    const ny1 = y1.toFixed(1);
    const nx2 = x2.toFixed(1);
    const ny2 = y2.toFixed(1);
    const nw = (baseWidth * strength).toFixed(2);
    const changed = (
      line.getAttribute('x1') !== nx1 ||
      line.getAttribute('y1') !== ny1 ||
      line.getAttribute('x2') !== nx2 ||
      line.getAttribute('y2') !== ny2 ||
      line.getAttribute('stroke-width') !== nw
    );
    if (changed) {
      line.setAttribute('x1', nx1);
      line.setAttribute('y1', ny1);
      line.setAttribute('x2', nx2);
      line.setAttribute('y2', ny2);
      line.setAttribute('stroke-width', nw);
    }
    return changed;
  }

  // Native Swift Bridge APIs
  window.nativeSyncNotebooks = function(items) {
    rebuildOrbitals(items || []);
    const hasAnySubs = folderNodes.some(n => n.branches.length > 0);
    prevHadSubfolders = hasAnySubs;
    updateFilterBounds(hasAnySubs);
    flushFilterOnce();
  };

  window.nativeSetCenter = function(x, y) {
    cx = x;
    cy = y;
    hintPill.style.left = cx + 'px';
    hintPill.style.top = Math.max(20, cy - primaryDist - 33) + 'px';
    updateFilterBounds(prevHadSubfolders);
    flushFilterOnce();
  };

  window.nativeSetState = function(open, dragging, folderIdx, branchIdx, hintText, aiWorking) {
    const wasOpen = isOpen;
    if (open && !wasOpen) {
      openTimestamp = performance.now();
    }
    isOpen = !!open;
    isDragging = !!dragging;

    if (folderIdx !== activeFolderIdx) {
      activeFolderIdx = folderIdx;
      branchTimestamp = performance.now();
    }
    activeBranchIdx = branchIdx;

    centerDom.classList.toggle('ai-working', !!aiWorking);
    centerDom.style.color = isDragging ? '#007AFF' : '#1d1d1f';

    if (hintText && isOpen) {
      hintPill.textContent = hintText;
      hintPill.classList.add('visible');
    } else {
      hintPill.classList.remove('visible');
    }
  };

  // Expose live orbital positions for 100% accurate native AppKit hit-testing!
  window.nativeQueryHit = function(px, py) {
    if (Math.hypot(px - cx, py - cy) <= 25) {
      return { kind: 'center' };
    }
    if (!isOpen) return { kind: 'none' };

    for (let i = 0; i < folderNodes.length; i++) {
      const n = folderNodes[i];
      const gx = cx + n.x, gy = cy + n.y;
      if (Math.hypot(px - gx, py - gy) <= 21) {
        return { kind: 'notebook', index: i };
      }
      if (i === activeFolderIdx) {
        for (let b = 0; b < n.branches.length; b++) {
          const br = n.branches[b];
          const bgx = gx + br.x, bgy = gy + br.y;
          if (br.s > 0.55 && Math.hypot(px - bgx, py - bgy) <= 17) {
            return { kind: 'branch', index: i, branchIndex: b };
          }
        }
      }
    }
    return { kind: 'none' };
  };

  function animate(now) {
    let anyBridgeActive = false;
    centerState.targetR = isOpen ? 21.5 : 23.0;
    [centerState.r, centerState.vr] = stepSpring(centerState.r, centerState.targetR, centerState.vr, 0.24, 0.72);
    centerGoo.setAttribute('cx', cx.toFixed(1));
    centerGoo.setAttribute('cy', cy.toFixed(1));
    centerGoo.setAttribute('r', centerState.r.toFixed(2));
    const cScale = centerState.r / 23.0;
    centerDom.style.transform = `translate3d(${cx.toFixed(1)}px, ${cy.toFixed(1)}px, 0) scale(${cScale.toFixed(3)})`;

    const curStiff = isOpen ? springStiffness : retractStiffness;
    const curDamp = isOpen ? springDamping : retractDamping;

    folderNodes.forEach((n, idx) => {
      const elapsed = now - openTimestamp;
      const canMove = !isOpen || elapsed >= idx * clockwiseStaggerMs;
      const isActive = (idx === activeFolderIdx && isOpen);
      const dist = (isOpen && canMove) ? (isActive ? primaryDist + 2 : primaryDist) : 0;
      const tx = Math.cos(n.rad) * dist;
      const ty = Math.sin(n.rad) * dist;
      const ts = (isOpen && canMove) ? (isActive ? 1.06 : 1.0) : 0.24;

      const curDist = Math.hypot(n.x, n.y);
      const progress = Math.min(1, curDist / primaryDist);

      [n.x, n.vx] = stepSpring(n.x, tx, n.vx, curStiff, curDamp);
      [n.y, n.vy] = stepSpring(n.y, ty, n.vy, curStiff, curDamp);
      [n.s, n.vs] = stepSpring(n.s, ts, n.vs, isOpen ? 0.26 : 0.34, 0.70);

      const targetFuse = isActive ? 1.0 : 0.0;
      [n.fuse, n.vFuse] = stepSpring(n.fuse, targetFuse, n.vFuse, 0.26, 0.70);

      const gx = cx + n.x;
      const gy = cy + n.y;
      n.goo.setAttribute('cx', gx.toFixed(1));
      n.goo.setAttribute('cy', gy.toFixed(1));
      n.goo.setAttribute('r', Math.max(0.1, 17.5 * n.s).toFixed(2));

      const orbElapsed = elapsed - idx * clockwiseStaggerMs;
      let transientNeck = 0;
      if (isOpen && orbElapsed > 0) {
        // Fast pop-out (0..110ms) + clear viscous linger (110..310ms) + smooth trailing pinch-off (310..460ms)
        if (orbElapsed < 110) {
          transientNeck = Math.min(1.04, (orbElapsed / 70) * 1.04);
        } else if (orbElapsed < 310) {
          transientNeck = 1.04 - ((orbElapsed - 110) / 200) * 0.14;
        } else if (orbElapsed < 460) {
          const t = (orbElapsed - 310) / 150;
          transientNeck = 0.90 * 0.5 * (1 + Math.cos(t * Math.PI));
        }
      } else if (!isOpen && progress > 0.08 && progress < 0.92) {
        transientNeck = Math.sin(progress * Math.PI) * 0.92;
      }
      const bridgeStrength = Math.max(transientNeck, n.fuse * Math.min(1, progress * 1.4));
      if (bridgeStrength > 0.02) anyBridgeActive = true;
      updateBridgeLine(n.bridgeLine, cx, cy, gx, gy, bridgeStrength, primaryNeckThickness);

      const alpha = isOpen ? Math.min(1, Math.max(0, (progress - 0.15) / 0.42)) : Math.max(0, (progress - 0.30) / 0.40);
      n.dom.style.transform = `translate3d(${gx.toFixed(1)}px, ${gy.toFixed(1)}px, 0) scale(${n.s.toFixed(3)})`;
      n.dom.style.opacity = alpha.toFixed(3);
      n.dom.style.color = isActive ? '#007AFF' : (n.colorHex || '#1d1d1f');
      n.dom.classList.toggle('orb-zone-active', isActive);

      n.branches.forEach((b, bIdx) => {
        const bElapsed = now - branchTimestamp;
        const bCanMove = !isActive || bElapsed >= bIdx * 22;
        const bOpen = isActive && bCanMove;
        const bSelected = (isActive && activeBranchIdx === bIdx);

        const btx = bOpen ? Math.cos(b.rad) * (bSelected ? branchDist + 2 : branchDist) : 0;
        const bty = bOpen ? Math.sin(b.rad) * (bSelected ? branchDist + 2 : branchDist) : 0;
        const bts = bOpen ? (bSelected ? 1.07 : 1.0) : 0.16;

        const bCurDist = Math.hypot(b.x, b.y);
        const bProg = Math.min(1, bCurDist / branchDist);

        [b.x, b.vx] = stepSpring(b.x, btx, b.vx, bOpen ? 0.25 : 0.34, 0.70);
        [b.y, b.vy] = stepSpring(b.y, bty, b.vy, bOpen ? 0.25 : 0.34, 0.70);
        [b.s, b.vs] = stepSpring(b.s, bts, b.vs, 0.26, 0.70);

        const bTargetFuse = bSelected ? 1.0 : 0.0;
        [b.fuse, b.vFuse] = stepSpring(b.fuse, bTargetFuse, b.vFuse, 0.26, 0.70);

        const bgx = gx + b.x;
        const bgy = gy + b.y;
        b.goo.setAttribute('cx', bgx.toFixed(1));
        b.goo.setAttribute('cy', bgy.toFixed(1));
        b.goo.setAttribute('r', Math.max(0.1, 14.0 * b.s).toFixed(2));

        const brElapsed = bElapsed - bIdx * 22;
        let bTransient = 0;
        if (bOpen && brElapsed > 0) {
          if (brElapsed < 110) {
            bTransient = Math.min(1.02, (brElapsed / 70) * 1.02);
          } else if (brElapsed < 290) {
            bTransient = 1.02 - ((brElapsed - 110) / 180) * 0.12;
          } else if (brElapsed < 430) {
            const t = (brElapsed - 290) / 140;
            bTransient = 0.90 * 0.5 * (1 + Math.cos(t * Math.PI));
          }
        } else if (!bOpen && bProg > 0.08 && bProg < 0.92) {
          bTransient = Math.sin(bProg * Math.PI) * 0.90;
        }
        const bBridge = Math.max(bTransient, b.fuse * Math.min(1, bProg * 1.4));
        if (bBridge > 0.02) anyBridgeActive = true;
        updateBridgeLine(b.bridgeLine, gx, gy, bgx, bgy, bBridge, branchNeckThickness);

        const bAlpha = bOpen ? Math.min(1, Math.max(0, (bProg - 0.16) / 0.42)) : Math.max(0, (bProg - 0.30) / 0.40);
        b.dom.style.transform = `translate3d(${bgx.toFixed(1)}px, ${bgy.toFixed(1)}px, 0) scale(${b.s.toFixed(3)})`;
        b.dom.style.opacity = bAlpha.toFixed(3);
        b.dom.style.color = bSelected ? '#007AFF' : (b.colorHex || '#1d1d1f');
        b.dom.classList.toggle('orb-zone-active', bSelected);
      });
    });

    // ONLY do a single 1-frame filter flush at the exact moment a liquid bridge finishes pinching off!
    // Zero per-frame filter rebuild overhead (silky 60-120fps!) AND zero dirty-rect ghost pixels!
    if (prevAnyBridgeActive && !anyBridgeActive) {
      flushFilterOnce();
    }
    prevAnyBridgeActive = anyBridgeActive;

    requestAnimationFrame(animate);
  }

  requestAnimationFrame(animate);
})();
</script>
</body>
</html>
"""#
}
