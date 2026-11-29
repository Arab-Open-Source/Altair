const toggle = document.querySelector<HTMLButtonElement>('[data-theme-toggle]');

function syncThemeButton() : void {
  if (!toggle) return;
  const dark = document.documentElement.getAttribute('data-theme') === 'dark';
  const label = dark ? 'Switch to light theme' : 'Switch to dark theme';
  toggle.setAttribute('aria-label', label);
  toggle.setAttribute('title', label);
  toggle.setAttribute('aria-pressed', String(dark));
}

toggle?.addEventListener('click', () => {
  const next = document.documentElement.getAttribute('data-theme') === 'dark' ? 'light' : 'dark';
  document.documentElement.setAttribute('data-theme', next);
  try {
    localStorage.setItem('altair-theme', next);
  } catch {}
  syncThemeButton();
});

syncThemeButton();
