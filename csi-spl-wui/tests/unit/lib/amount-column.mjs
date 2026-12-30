// SPL-8062: a 36-row amount column as a bank table in a post writes it: a
// U+2212 minus, a plus sign, a space between thousands and two decimals. The
// amounts are made up. `asc` is the order from smallest to biggest; `rows` is
// a fixed shuffle of it (the author's order), written with the given mark.
const ASC = [
  '−5 321.47', '−3 870.00', '−2 914.60', '−1 768.25', '−1 502.90', '−987.31',
  '−846.05', '−612.44', '−498.70', '−375.18', '−260.00', '−204.99',
  '−150.36', '−118.02', '−97.45', '−83.60', '−71.09', '−64.99',
  '−58.13', '−49.90', '−42.27', '−37.80', '−31.55', '−28.04',
  '−24.90', '−19.99', '−16.75', '−13.20', '−10.08', '−9.95',
  '−7.30', '−4.61', '−2.85', '−1.07', '+21.36', '+21.84',
]

/** The column with '.' or ',' decimals: { rows, asc }. */
export function amountColumn(mark) {
  const asc = ASC.map((s) => s.replace('.', mark))
  /* 7 and 36 share no factor: every row comes once, none in its place's order */
  return { asc, rows: asc.map((_, i) => asc[(i * 7 + 5) % asc.length]) }
}
