const controls = document.querySelector('.gallery-controls');
const shot = document.querySelector('#shot');
const link = document.querySelector('#shot-link');
const caption = document.querySelector('#shot-caption');
const pages = {
  layout: ['layout-reference', '分区画布', '选择显示器，拖动分隔线或直接输入比例。'],
  modes: ['modes', '工作模式', '勾选已经打开的窗口，保存位置和大小。'],
  rules: ['rules', '应用分区', '选择窗口、屏幕与分区，再预览归位。'],
};
let page = 'layout';
let theme = 'dark';

controls.addEventListener('click', (event) => {
  const button = event.target.closest('button');
  if (!button) return;

  if (button.dataset.page) page = button.dataset.page;
  if (button.dataset.theme) theme = button.dataset.theme;
  for (const option of controls.querySelectorAll('button')) {
    option.setAttribute('aria-pressed', String(option.dataset.page === page || option.dataset.theme === theme));
  }

  const [filename, name, description] = pages[page];
  const src = `screenshots/${filename}-${theme}.png`;
  shot.src = src;
  shot.alt = `${name}：${description}`;
  link.href = src;
  link.setAttribute('aria-label', `查看${name}的原尺寸截图`);
  caption.textContent = shot.alt;
});
controls.hidden = false;
