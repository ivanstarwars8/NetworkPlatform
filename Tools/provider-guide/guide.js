'use strict';
// Match the client envelope without normalizing signed query strings.
function importLink(address) {
  function reject(message) { throw new Error(message); }
  if (!address) reject('Введите HTTPS-адрес подписки.');
  if (address.length > 8192) reject('Адрес длиннее 8 192 байт.');
  if (!/^https:\/\//i.test(address)) reject('Адрес должен начинаться с https://');
  if (/[^\x21-\x7e]/.test(address)) reject('Замените пробелы и кириллицу в пути на коды UTF-8. Для домена используйте Punycode.');
  if (address.includes('#')) reject('Уберите фрагмент после # вместе со знаком #.');
  let decoded;
  try { decoded = decodeURIComponent(address); }
  catch { reject('Проверьте кодирование %XX и UTF-8.'); }
  if (/[\p{Cc}\\]/u.test(decoded)) reject('Нельзя использовать управляющие символы или обратные косые черты.');
  const raw = address.slice(8).split(/[/?]/,1)[0];
  const match = raw.match(/^(\[[0-9A-Fa-f:.]+\]|[a-zA-Z0-9.-]+)(?::([0-9]{1,5}))?$/);
  if (!match) reject('Проверьте домен и порт. Удалите логин и пароль.');
  const [,host,port] = match;
  if (port && (+port < 1 || +port > 65535)) reject('Допустимые порты от 1 до 65535.');
  if (host.startsWith('[')) {
    if (!host.includes(':')) reject('В скобках укажите адрес IPv6.');
  } else {
    const labels = host.split('.');
    const end = labels[labels.length-1];
    const ipv4 = labels.length === 4 && labels.every(n => /^(0|[1-9]\d{0,2})$/.test(n) && +n <= 255);
    if (!ipv4 && (host.length > 253 || !/[a-z]/i.test(end) || /^0x[0-9a-f]*$/i.test(end) ||
        labels.some(label => !/^(?!-)[a-zA-Z0-9-]{1,63}(?<!-)$/.test(label))))
      reject('Укажите корректное доменное имя или IP-адрес.');
  }
  if (/[^a-zA-Z0-9\-._~!$&'()*+,;=:@/?%]/.test(address.slice(8 + raw.length)))
    reject('Закодируйте специальные символы в адресе.');
  try { new URL(address); } catch { reject('Проверьте синтаксис адреса и порта.'); }
  const encoded = encodeURIComponent(address).replace(/[!'()*]/g, c => '%' + c.charCodeAt(0).toString(16).toUpperCase());
  return 'gobullscope://import?url=' + encoded;
}

const byId = id => document.getElementById(id);
const source = byId('source'), output = byId('result'), warning = byId('warning');
const grab = byId('grab'), tabLink = byId('tab-link'), tabHTML = byId('tab-html');
let html = false;
function update() {
  tabHTML.setAttribute('aria-pressed',String(html));
  tabLink.setAttribute('aria-pressed',String(!html));
  grab.querySelector('span').textContent = html ? 'Копировать HTML' : 'Копировать ссылку';
  try {
    const link = importLink(source.value);
    output.textContent = html ? '<a href="' + link + '" rel="noreferrer">Открыть в Go Bull Smart Engine</a>' : link;
    output.hidden = false;
    warning.textContent = '';
    grab.disabled = false;
    source.setAttribute('aria-invalid','false');
  } catch (e) {
    output.textContent = '';
    output.hidden = true;
    warning.textContent = e.message;
    grab.disabled = true;
    source.setAttribute('aria-invalid','true');
  }
  output.scrollTop = 0;
}
source.addEventListener('input', update);
source.addEventListener('paste', e => {
  if (e.clipboardData && /[\r\n]/.test(e.clipboardData.getData('text'))) {
    e.preventDefault();
    source.value = '';
    update();
    warning.textContent = 'Вставьте один адрес без переноса строки.';
  }
});
source.addEventListener('focus', () => { if(source.value === source.defaultValue) source.select(); });
byId('sample').onclick = () => { source.value = source.defaultValue; update(); };
byId('clear').onclick = () => { source.value = ''; update(); source.focus(); };
tabLink.onclick = () => { html = false; update(); };
tabHTML.onclick = () => { html = true; update(); };
update();

let timeout;
function tell(text) {
  clearTimeout(timeout);
  byId('notice').textContent = text;
  timeout = setTimeout(() => byId('notice').textContent = '', 2600);
}
async function copy(element) {
  const text = element.textContent;
  if (!text) return;
  try {
    await navigator.clipboard.writeText(text);
    tell('Скопировано');
  } catch {
    const range = document.createRange();
    range.selectNodeContents(element);
    const selection = window.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
    let ok = false;
    try { ok = document.execCommand('copy'); } catch {}
    if (ok) selection.removeAllRanges();
    tell(ok ? 'Скопировано' : 'Скопируйте выделенный текст вручную');
  }
}
grab.onclick = () => copy(output);
for (const button of document.querySelectorAll('.take')) {
  button.onclick = () => copy(button.closest('.snippet').querySelector('code'));
}

const chapters = Array.from(document.querySelectorAll('section.chapter'));
const navLinks = Array.from(document.querySelectorAll('#toc a'));
const entries = chapters.map((section,i) => {
  const heading = section.querySelector('h2').firstChild.textContent;
  // Do not index generated links or keys.
  const text = section.id === 'generator' ? 'HTTPS HTML импорт' :
    [...section.querySelectorAll('h3,p,td,li,pre')].map(n=>n.textContent).join(' ').replace(/\s+/g,' ');
  return {heading, text, href:navLinks[i].hash};
});
const search = byId('search'), query = byId('query'), matches = byId('matches');
function results() {
  const term = query.value.toLowerCase().trim();
  matches.replaceChildren();
  for (const {heading,text,href} of entries) {
    const pos = text.toLowerCase().indexOf(term);
    if (pos < 0 && !heading.toLowerCase().includes(term)) continue;
    const link = document.createElement('a');
    link.href = href;
    link.textContent = heading;
    if (term && pos >= 0) {
      const excerpt = document.createElement('small');
      const mark = document.createElement('mark');
      mark.textContent = text.slice(pos,pos+term.length);
      excerpt.append((pos>38?'…':'') + text.slice(Math.max(0,pos-38),pos), mark,
        text.slice(pos+term.length,pos+term.length+82) + (text.length>pos+term.length+82?'…':''));
      link.append(excerpt);
    }
    link.onclick = () => search.close();
    matches.append(link);
  }
  if (!matches.childElementCount) {
    const note = document.createElement('p');
    note.textContent = 'Совпадений нет. Попробуйте другое слово.';
    matches.append(note);
  }
  matches.scrollTop = 0;
}
function drawer(show) {
  document.body.classList.toggle('drawer',show);
  byId('menu').setAttribute('aria-expanded',String(show));
}
byId('menu').onclick = () => drawer(!document.body.classList.contains('drawer'));
byId('backdrop').onclick = () => drawer(false);
byId('toc').onclick = () => drawer(false);
document.querySelector('.brand').onclick = () => drawer(false);
function find() {
  drawer(false);
  results();
  search.showModal();
  query.focus();
  query.select();
}
query.oninput = results;
query.onkeydown = e => { if(e.key==='Enter') matches.querySelector('a')?.click(); };
byId('dismiss').onclick = () => search.close();
byId('find').onclick = find;
search.onclick = e => { if (e.target === search) search.close(); };
document.addEventListener('keydown', e => {
  if (e.key==='Escape') { drawer(false); if (search.open) { e.preventDefault(); search.close(); } }
  if (!search.open && ((e.key==='/' && e.target!==source) || ((e.ctrlKey || e.metaKey) && e.key.toLowerCase()==='k'))) {
    e.preventDefault(); find();
  }
});
function highlight() {
  let index = 0;
  chapters.forEach((section,i) => { if(section.getBoundingClientRect().top<=145) index=i; });
  if (innerHeight+scrollY>=document.documentElement.scrollHeight-4) index=chapters.length-1;
  navLinks.forEach((link,i)=> {
    if (i===index) link.setAttribute('aria-current','location');
    else link.removeAttribute('aria-current');
  });
}
addEventListener('scroll',highlight,{passive:true});
addEventListener('resize',highlight);
highlight();
