const dialog = document.querySelector<HTMLDialogElement>('[data-mobile-nav]');
const openButton = document.querySelector<HTMLButtonElement>('[data-mobile-nav-open]');

function openNavigation() : void {
  if (!dialog) return;
  dialog.showModal();
  document.body.classList.add('dialog-open');
}

function closeNavigation() : void {
  dialog?.close();
}

openButton?.addEventListener('click', openNavigation);
document.querySelectorAll<HTMLButtonElement>('[data-mobile-nav-close]').forEach((button) => {
  button.addEventListener('click', closeNavigation);
});
dialog?.addEventListener('close', () => document.body.classList.remove('dialog-open'));
dialog?.addEventListener('click', (event) => {
  if (event.target === dialog) closeNavigation();
});
dialog?.querySelectorAll('a[href]').forEach((link) => {
  link.addEventListener('click', closeNavigation);
});
