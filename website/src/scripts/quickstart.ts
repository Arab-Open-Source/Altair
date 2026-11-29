const root = document.querySelector<HTMLElement>('[data-quickstart]');

if (root) {
  const tabs = Array.from(root.querySelectorAll<HTMLButtonElement>('[data-quickstart-tab]'));
  const panels = Array.from(root.querySelectorAll<HTMLElement>('[data-quickstart-panel]'));
  const copyButton = root.querySelector<HTMLButtonElement>('[data-quickstart-copy]');
  let active = 0;

  function selectStep(index : number, focus = false) : void {
    active = (index + tabs.length) % tabs.length;
    if (root) root.dataset.ready = 'true';
    tabs.forEach((tab, tabIndex) => {
      const selected = tabIndex === active;
      tab.setAttribute('aria-selected', String(selected));
      tab.tabIndex = selected ? 0 : -1;
      if (selected && focus) tab.focus();
    });
    panels.forEach((panel, panelIndex) => {
      if (panelIndex === active) panel.dataset.active = 'true';
      else delete panel.dataset.active;
    });
  }

  tabs.forEach((tab, index) => {
    tab.addEventListener('click', () => selectStep(index));
    tab.addEventListener('keydown', (event) => {
      if (event.key === 'ArrowRight') selectStep(index + 1, true);
      else if (event.key === 'ArrowLeft') selectStep(index - 1, true);
      else if (event.key === 'Home') selectStep(0, true);
      else if (event.key === 'End') selectStep(tabs.length - 1, true);
    });
  });

  async function copyText(text : string) : Promise<void> {
    if (!navigator.clipboard) throw new Error('Clipboard API unavailable');
    await navigator.clipboard.writeText(text);
  }

  copyButton?.addEventListener('click', async () => {
    const code = panels[active]?.dataset.quickstartCopyText ?? panels[active]?.querySelector('code')?.textContent ?? '';
    const label = copyButton.querySelector('span');
    try {
      await copyText(code);
      if (label) label.textContent = 'Copied';
      copyButton?.classList.add('is-copied');
    } catch {
      if (label) label.textContent = 'Failed';
    }
    window.setTimeout(() => {
      if (label) label.textContent = 'Copy';
      copyButton?.classList.remove('is-copied');
    }, 1600);
  });

  selectStep(0);
}
