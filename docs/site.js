const root = document.documentElement;
const theme = document.querySelector('.theme');
const menu = document.querySelector('.menu');
const nav = document.querySelector('#nav');

function applyTheme(name) {
  root.dataset.theme = name;
  theme.setAttribute('aria-label', name === 'dark' ? 'Switch to light mode' : 'Switch to dark mode');
  document.querySelector('meta[name="theme-color"]').content = getComputedStyle(root).getPropertyValue('--bg').trim();
}

applyTheme(root.dataset.theme);
theme.addEventListener('click', () => {
  applyTheme(root.dataset.theme === 'dark' ? 'light' : 'dark');
  try { localStorage.setItem('theme', root.dataset.theme); } catch { /* Optional preference. */ }
});
theme.hidden = false;

function setMenu(open) {
  menu.setAttribute('aria-expanded', String(open));
  nav.parentElement.classList.toggle('nav-open', open);
  if (open) nav.querySelector('a').focus({ preventScroll: true });
}

menu.addEventListener('click', () => setMenu(menu.getAttribute('aria-expanded') !== 'true'));
document.addEventListener('click', event => {
  if (!menu.contains(event.target)) setMenu(false);
});
document.addEventListener('focusin', event => {
  if (!menu.contains(event.target) && !nav.contains(event.target)) setMenu(false);
});
// The breakpoint depends on the space available at the reader's font size.
new ResizeObserver(() => {
  if (!menu.getClientRects().length) setMenu(false);
}).observe(menu);
document.addEventListener('keydown', event => {
  if (event.key === 'Escape' && menu.getAttribute('aria-expanded') === 'true') {
    setMenu(false);
    menu.focus();
  }
});
menu.hidden = false;

// Keep the native disclosure controls useful even without scripting.
const screens = document.querySelectorAll('.screen');
const views = document.querySelectorAll('.views details');
views.forEach((view, index) => {
  view.addEventListener('toggle', () => {
    if (!view.open) return;
    views.forEach(other => { if (other !== view) other.open = false; });
    screens.forEach((screen, i) => { screen.hidden = index !== i; });
  });
});

const expand = document.querySelector('.expand');
const dialog = document.querySelector('#preview');
const [previous, next, closePreview] = dialog.querySelectorAll('button');
const panels = ['Controls', 'Gestures', 'Status', 'General'];
let panelIndex;

function displayPanel(index) {
  panelIndex = (index + screens.length) % screens.length;
  const image = new Image();
  image.alt = screens[panelIndex].alt;
  image.src = screens[panelIndex].src;
  image.width = Number(screens[panelIndex].getAttribute('width'));
  image.height = Number(screens[panelIndex].getAttribute('height'));
  dialog.querySelector('.preview-image').replaceChildren(image);
  dialog.querySelector('strong').textContent = panels[panelIndex];
  dialog.scrollTop = 0;
}

if (dialog.showModal) {
  expand.hidden = false;
  expand.addEventListener('click', () => {
    displayPanel([...screens].findIndex(screen => !screen.hidden));
    dialog.showModal();
  });
  previous.addEventListener('click', () => displayPanel(panelIndex - 1));
  next.addEventListener('click', () => displayPanel(panelIndex + 1));
  closePreview.addEventListener('click', () => dialog.close());
  dialog.addEventListener('keydown', event => {
    if (event.key === 'ArrowLeft') displayPanel(panelIndex - 1);
    if (event.key === 'ArrowRight') displayPanel(panelIndex + 1);
  });
  dialog.addEventListener('click', event => {
    if (event.target === dialog) dialog.close();
  });
}

// Local demonstration only. No audio, system controls or device permissions.
const wave = document.querySelector('.wave');
const pad = document.querySelector('.pad');
const hud = pad.querySelector('.hud');
const icon = hud.querySelector('use');
const meter = hud.querySelector('.segments');
const readout = hud.querySelector('.readout');
const hint = document.querySelector('.hint span');
const feedback = document.querySelector('#feedback');
const previews = document.querySelectorAll('[data-preview]');
const corners = pad.querySelectorAll('.corner');
const edges = new Map([...pad.querySelectorAll('.edge')].map(edge => [edge.dataset.gesture, edge]));
const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)');
const guidance = {
  volume: 'Drag the right edge up or down to change the volume.',
  brightness: 'Drag the left edge up or down to adjust screen brightness.',
  keyboard: 'Drag the top edge to adjust the keyboard backlight.',
  music: 'Swipe the bottom edge left or right to skip a track.',
  corners: 'Click either bottom corner to mute or unmute.'
};

let muted = false;
let direction = 1;
let animation;
let drag;

function activate(name) {
  cancelAnimationFrame(animation);
  const changed = name !== pad.dataset.active;
  pad.dataset.active = name;
  wave.style.removeProperty('--strength');
  hint.textContent = guidance[name];
  for (const [key, edge] of edges) edge.classList.toggle('is-active', key === name);
  for (const button of previews) button.setAttribute('aria-pressed', String(button.dataset.preview === name));
  if (changed && !reducedMotion.matches) {
    hud.animate([{ transform: 'scale(.9)', opacity: .7 }, { transform: 'scale(1)', opacity: 1 }],
      { duration: 230, easing: 'cubic-bezier(.22, 1, .36, 1)' });
  }
}

function setMuted(value) {
  muted = value;
  for (const corner of corners) corner.setAttribute('aria-pressed', String(value));
}

function showIcon(id, text = '') {
  const href = 'assets/icons.svg#' + id + '-fill';
  if (icon.getAttribute('href') !== href) icon.setAttribute('href', href);
  meter.hidden = Boolean(text);
  readout.textContent = text;
}

function position(edge, percent) {
  edge.style.setProperty('--pos', percent + '%');
  edge.style.setProperty('--level', percent / 100);
}

function adjust(name, amount, previewOnly = false) {
  const edge = edges.get(name);
  const percent = Math.max(0, Math.min(100, Math.round(amount)));
  if (!previewOnly) {
    edge.setAttribute('aria-valuenow', percent);
    edge.setAttribute('aria-valuetext', percent + '%');
  }
  position(edge, percent);
  meter.style.setProperty('--meter', Math.round(percent * .16) * 6.25 + '%');
  if (name === 'volume') {
    wave.style.setProperty('--strength', .27 + percent * .0062);
    if (muted) setMuted(false);
    showIcon(percent === 0 ? 'speaker-none' : percent < 45 ? 'speaker-low' : 'speaker-high');
  } else {
    if (name === 'brightness') pad.style.setProperty('--light', percent / 100);
    showIcon(name === 'brightness' ? 'sun' : 'keyboard');
  }
}

function toggleMute() {
  activate('corners');
  setMuted(!muted);
  if (muted) wave.style.setProperty('--strength', .16);
  showIcon(muted ? 'speaker-slash' : 'speaker-high', muted ? 'Muted' : 'Unmuted');
  feedback.textContent = readout.textContent + '. ' + guidance.corners;
}

// A swipe changes exactly one track. The sample playlist wraps at either end.
function skip(delta) {
  const edge = edges.get('music');
  direction = Math.sign(delta) || 1;
  const track = (Number(edge.getAttribute('aria-valuenow')) - 1 + delta + 12) % 12 + 1;
  edge.setAttribute('aria-valuenow', track);
  edge.setAttribute('aria-valuetext', 'Track ' + track);
  showIcon(direction > 0 ? 'skip-forward' : 'skip-back', edge.getAttribute('aria-valuetext'));
  feedback.textContent = edge.getAttribute('aria-valuetext') + '. ' + guidance.music;
}

function tween(start, end, paint) {
  if (reducedMotion.matches) return paint(end);
  const then = performance.now();
  function frame(now) {
    const t = Math.min(1, Math.max(0, (now - then) / 670));
    const eased = 1 - (1 - t) ** 3;
    paint(start + (end - start) * eased);
    if (t < 1) animation = requestAnimationFrame(frame);
  }
  animation = requestAnimationFrame(frame);
}

function preview(name) {
  if (drag) return;
  if (name === 'corners') return toggleMute();
  activate(name);
  const edge = edges.get(name);
  if (name === 'music') {
    skip(1);
    tween(18, 82, value => position(edge, value));
  } else {
    const end = Number(edge.getAttribute('aria-valuenow'));
    tween(end > 49 ? end - 38 : end + 38, end, value => adjust(name, value, true));
    feedback.textContent = guidance[name] + ' ' + end + '%.';
  }
}

function point(event) {
  const { bounds, vertical } = drag;
  const ratio = vertical ? (bounds.bottom - event.clientY) / bounds.height : (event.clientX - bounds.left) / bounds.width;
  return Math.min(100, Math.max(0, ratio * 100));
}

function start(event) {
  if (drag || !event.isPrimary || event.button !== 0) return;
  const edge = event.currentTarget;
  const name = edge.dataset.gesture;
  activate(name);
  edge.setPointerCapture(event.pointerId);
  drag = {
    id: event.pointerId,
    name,
    vertical: edge.getAttribute('aria-orientation') === 'vertical',
    bounds: edge.querySelector('.rail').getBoundingClientRect()
  };
  drag.origin = point(event);
  move(event);
}

function move(event) {
  if (event.pointerId !== drag?.id) return;
  const { name } = drag;
  if (name === 'music') {
    position(edges.get(name), point(event));
    showIcon(point(event) < drag.origin ? 'skip-back' : 'skip-forward', 'Swipe');
  } else {
    adjust(name, point(event));
  }
}

function finish(event) {
  if (!drag || (event && event.pointerId !== drag.id)) return;
  const { name, origin, id } = drag;
  const edge = edges.get(name);
  if (name === 'music') {
    if (event?.type === 'pointerup') {
      const delta = point(event) - origin;
      // A click on either half also works for people who can't drag.
      skip(Math.abs(delta) > 5 ? Math.sign(delta) : origin < 50 ? -1 : 1);
    } else {
      showIcon('music-notes', 'Track ' + edge.getAttribute('aria-valuenow'));
    }
  } else {
    if (event?.type === 'pointerup') adjust(name, point(event));
    feedback.textContent = edge.getAttribute('aria-valuetext');
  }
  drag = null;
  if (edge.hasPointerCapture(id)) edge.releasePointerCapture(id);
}

// Changing windows or entering the back/forward cache can swallow pointerup.
window.addEventListener('blur', () => finish());
window.addEventListener('pagehide', () => finish());
document.addEventListener('visibilitychange', () => { if (document.hidden) finish(); });
pad.addEventListener('pointerdown', event => {
  if (event.pointerType === 'touch' && !event.isPrimary) finish();
});

function keyAdjust(event, name) {
  if (drag || name === 'corners') return;
  const edge = edges.get(name);
  const value = Number(edge.getAttribute('aria-valuenow'));
  const step = name === 'music' ? 1 : event.shiftKey && event.altKey ? 1 : 5;
  const actions = {
    ArrowLeft: -step, ArrowDown: -step, ArrowRight: step, ArrowUp: step,
    Home: Number(edge.getAttribute('aria-valuemin')) - value, End: Number(edge.getAttribute('aria-valuemax')) - value
  };
  if (!Object.hasOwn(actions, event.key)) return;
  event.preventDefault();
  activate(name);
  if (name === 'music') {
    skip(actions[event.key]);
    tween(50, direction > 0 ? 85 : 15, offset => position(edge, offset));
  } else {
    adjust(name, value + actions[event.key]);
    feedback.textContent = edge.getAttribute('aria-valuetext');
  }
}

for (const [name, edge] of edges) {
  edge.tabIndex = 0;
  edge.addEventListener('keydown', event => keyAdjust(event, name));
  edge.addEventListener('pointerdown', start);
  edge.addEventListener('pointermove', move);
  edge.addEventListener('pointerup', finish);
  edge.addEventListener('lostpointercapture', finish);
  edge.addEventListener('pointercancel', finish);
}

for (const button of previews) {
  button.addEventListener('click', () => preview(button.dataset.preview));
  button.addEventListener('keydown', event => keyAdjust(event, button.dataset.preview));
}
for (const corner of corners) {
  corner.disabled = false;
  corner.addEventListener('click', () => { if (!drag) toggleMute(); });
}

pad.removeAttribute('aria-hidden');
document.querySelector('.gesture-guide').hidden = true;
document.querySelector('.switcher').hidden = false;
document.querySelector('.hint').hidden = false;
preview('volume');
