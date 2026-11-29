async function copyText(text : string) : Promise<void> {
  if (!navigator.clipboard) throw new Error('Clipboard API unavailable');
  await navigator.clipboard.writeText(text);
}

document.querySelectorAll<HTMLButtonElement>('[data-code-copy]').forEach((button) => {
  const code = button.closest('.code-block')?.querySelector('code');
  const label = button.querySelector('span');
  button.addEventListener('click', async () => {
    try {
      await copyText(code?.textContent ?? '');
      if (label) label.textContent = 'Copied';
      button.classList.add('is-copied');
    } catch {
      if (label) label.textContent = 'Failed';
    }
    window.setTimeout(() => {
      if (label) label.textContent = 'Copy';
      button.classList.remove('is-copied');
    }, 1600);
  });
});
