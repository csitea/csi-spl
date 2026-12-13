/**
 * The query of an address as a plain object, one own key per parameter (the
 * last of a repeated one wins). Built by Object.fromEntries, so a parameter
 * named __proto__ is an own key and never writes the object's prototype
 * (SPL-7841, CodeQL js/remote-property-injection).
 * @param {string} href
 * @returns {Record<string, string>}
 */
export function searchQuery(href) {
  return Object.fromEntries(new URL(href).searchParams)
}
