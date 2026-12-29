/** The languages of the app (spec 213 D4), by their own name. */
export const LANGUAGES = [
  { code: 'bg', name: 'Български', english: 'Bulgarian', iso: 'bg-BG', flag: '🇧🇬' },
  { code: 'en', name: 'English', english: 'English', iso: 'en-GB', flag: '🇬🇧' },
  { code: 'fi', name: 'Suomi', english: 'Finnish', iso: 'fi-FI', flag: '🇫🇮' },
  { code: 'sv', name: 'Svenska', english: 'Swedish', iso: 'sv-SE', flag: '🇸🇪' },
  { code: 'ru', name: 'Русский', english: 'Russian', iso: 'ru-RU', flag: '🇷🇺' },
  { code: 'de', name: 'Deutsch', english: 'German', iso: 'de-DE', flag: '🇩🇪' },
  { code: 'nl', name: 'Nederlands', english: 'Dutch', iso: 'nl-NL', flag: '🇳🇱' },
] as const
export type Language = (typeof LANGUAGES)[number]
export type Code = Language['code']
