export const BASE_PATH = import.meta.env.BASE_URL.replace(/\/$/, '');
export const BASE_URL = `${BASE_PATH}/`;
export const HOME_URL = BASE_PATH;

export function siteUrl(path : string) : string {
  return `${BASE_URL}${path.replace(/^\//, '')}`;
}
