const controls = document.querySelector('.gallery-controls');
const shot = document.querySelector('#shot');
const link = document.querySelector('#shot-link');
const caption = document.querySelector('#shot-caption');
const imageDirectory = new URL('.', shot.src);
const imageVersion = new URL(shot.src).search;
let selectedPage = controls.querySelector('[data-page][aria-pressed="true"]');
let selectedTheme = controls.querySelector('[data-theme][aria-pressed="true"]');

controls.addEventListener('click', (event) => {
  const button = event.target.closest('button');
  if (!button) return;
  if (button.dataset.page) {
    selectedPage.setAttribute('aria-pressed', 'false');
    selectedPage = button;
  } else if (button.dataset.theme) {
    selectedTheme.setAttribute('aria-pressed', 'false');
    selectedTheme = button;
  } else {
    return;
  }
  button.setAttribute('aria-pressed', 'true');

  const src = new URL(`${selectedPage.dataset.page}-${selectedTheme.dataset.theme}.png${imageVersion}`, imageDirectory).href;
  shot.src = src;
  shot.alt = selectedPage.dataset.caption;
  link.href = src;
  caption.textContent = shot.alt;
});
controls.hidden = false;

const rail = document.querySelector('.demo-rail');
const windows = rail.querySelectorAll('button');
for (const button of windows) {
  button.addEventListener('click', () => {
    for (const item of windows) {
      item.setAttribute('aria-pressed', String(item === button));
      document.getElementById(item.getAttribute('aria-controls')).hidden = item !== button;
    }
  });
}
rail.hidden = false;
