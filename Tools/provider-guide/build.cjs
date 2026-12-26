// Markdown to a single offline file. Run from any directory using NODE_PATH (see README).
const fs = require('node:fs');
const path = require('node:path');
const MarkdownIt = require('markdown-it');
const base = path.join(__dirname, '../../Documentation/Providers');
const doc = name => fs.readFileSync(path.join(base, name), 'utf8');
const read = name => fs.readFileSync(path.join(__dirname, name), 'utf8');
const md = new MarkdownIt({ html: false, linkify: false });
const esc = md.utils.escapeHtml;
const icon = name => '<svg aria-hidden="true" class="icon"><use href="#'+name+'"/></svg>';
const download = (name, title) => {
  const b64 = Buffer.from(doc(name)).toString('base64');
  return `<a class="download" download="${name}" href="data:application/octet-stream;base64,${b64}">${icon('save')}${esc(title)}</a>`;
};
const block = (title, raw, extra = '') =>
  `<div class="snippet"><div class="bar"><span>${esc(title)}</span>${extra}<button type="button" class="take" aria-label="Скопировать пример">${icon('copy')}Копировать</button></div><pre tabindex="0"><code>${esc(raw.trimEnd())}</code></pre></div>`;
md.renderer.rules.fence = (tokens, i) => block(tokens[i].info.toUpperCase(), tokens[i].content);
md.renderer.rules.table_open = () => '<div class="hscroll" tabindex="0"><table>';
md.renderer.rules.table_close = () => '</table></div>';
const topics = [
  ['start','Быстрый старт'], ['integration','Личный кабинет'], ['http','HTTP и заголовки'],
  ['source-info','Карточка источника'], ['suggestions','Рекомендации'],
  ['formats','Форматы и схемы'], ['limits','Лимиты'], ['refresh','Обновления'],
  ['curl','Проверка с curl'], ['diagnostics','Диагностика'], ['checklist','Чек-лист'],
  ['try-config','Проверка настройки'], ['conf','Формат .conf'], ['modules','Списки модулей']
];
const menu = [];
function navigation(id,label) {
  menu.push(`<a href="#${id}"><span>${esc(label)}</span></a>`);
}
function group(label) { menu.push('<p>'+label+'</p>'); }
function section(id, heading, body) {
  return `<section class="chapter" id="${id}"><h2>${esc(heading)}<a class="anchor" aria-label="Ссылка на раздел" href="#${id}">#</a></h2>${body}</section>`;
}
const articles = [];
let index = 0;
group('Начало');
navigation('generator','Генератор ссылки');
function article(name) {
  const [intro, ...parts] = doc(name)
    .replace(/^\[Скачать автономное руководство.*$/m, '')
    .replace(/\[Пояснение Apple о пользовательских схемах\]\(https:\/\/developer\.apple\.com[^)]+\)/, 'Источник — Apple, Defining a custom URL scheme for your app')
    .split(/^## /m);
  const title = intro.split('\n')[0].slice(2);
  if(name === 'README.md') {
    navigation('overview', 'Способы импорта');
    articles.push(section('overview', 'Способы импорта', md.render(intro.slice(title.length+2))));
  } else {
    group('Маршрутизация');
    navigation('config', 'Файлы и примеры');
    const lead = intro.split('\n').slice(4).join('\n');
    articles.push(section('config', title, md.render(lead) +
      ['example.conf', 'module.txt'].map(name => block(name, doc(name), download(name,'Скачать'))).join('')));
  }
  for(const part of parts) {
    const [id,label] = topics[index++];
    if (id === 'http') group('Подписки');
    if (id === 'curl') group('Тестирование');
    navigation(id, label);
    const [heading,...lines] = part.split('\n');
    const html = md.render(lines.join('\n'))
      .replaceAll('href="Configuration.md"', 'href="#config"')
      .replaceAll('href="module.txt"', 'href="#config"');
    articles.push(section(id, heading, html));
  }
}
article('README.md');
article('Configuration.md');
if(index !== topics.length) throw Error('Review navigation for new Markdown sections');
const guide = read('guide.html')
  .replace('/*STYLE*/', () => read('guide.css'))
  .replace('/*SCRIPT*/', () => read('guide.js'))
  .replace('<!--NAV-->', () => menu.join('\n'))
  .replace('<!--CONTENT-->', () => articles.join('\n'));
if (/(?:href|src)="(?!#|data:)/i.test(guide.split('<script>')[0])) throw Error('Unexpected nonlocal link');
const file = process.argv[2] || '/mnt/data/Go-Bull-Smart-Engine.html';
fs.writeFileSync(file, guide);
console.log('Generated', file, Buffer.byteLength(guide), 'bytes');
