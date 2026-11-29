const progress = document.querySelector<HTMLElement>('[data-reading-progress]');
const tocLinks = Array.from(document.querySelectorAll<HTMLAnchorElement>('.docs-toc a'));
const sections = tocLinks
  .map((link) => document.getElementById(link.getAttribute('href')?.slice(1) ?? ''))
  .filter((section): section is HTMLElement => Boolean(section));

let ticking = false;

function update() : void {
  const available = document.documentElement.scrollHeight - window.innerHeight;
  const ratio = available > 0 ? Math.min(1, Math.max(0, window.scrollY / available)) : 0;
  if (progress) progress.style.transform = `scaleX(${ratio})`;

  let currentId = '';
  const threshold = window.scrollY + window.innerHeight * 0.25;
  sections.forEach((section) => {
    if (section.offsetTop <= threshold) currentId = section.id;
  });
  tocLinks.forEach((link) => {
    const active = link.getAttribute('href') === `#${currentId}`;
    link.classList.toggle('is-active', active);
    if (active) link.setAttribute('aria-current', 'location');
    else link.removeAttribute('aria-current');
  });
  ticking = false;
}

window.addEventListener('scroll', () => {
  if (!ticking) {
    requestAnimationFrame(update);
    ticking = true;
  }
}, { passive: true });

update();
