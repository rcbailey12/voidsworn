'use strict';
// Give a month and day with no year ("Jan 2") its year, read from a reference date (issue 4619). Using the reference's
// own year breaks each New Year: on Dec 25 "Jan 2" is next year, and on Jan 5 "Dec 28" is last year.
const MONTHS = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
const DATE = new RegExp(`^(${MONTHS.join('|')})[a-z]* (\\d{1,2})(?:,? (20\\d\\d))?$`, 'i');
const DAY = 24 * 3600e3;

// Returns midnight UTC as a Date, or null for text that is not a real date. A written year always wins. Otherwise it is the
// real date nearest the reference and no more than aheadDays after it. A caller whose dates are nearly always past passes a
// small number, so an old date never jumps into the future.
function dateNear(text, reference, { aheadDays = Infinity } = {}) {
  const [, name, day, written] = DATE.exec(text.trim()) || [];
  const from = new Date(reference).getTime();
  if (!name || !Number.isFinite(from)) return null;
  const month = MONTHS.indexOf(name.toLowerCase());
  const inYear = year => {
    const date = new Date(Date.UTC(year, month, Number(day)));
    return date.getUTCMonth() === month ? date : null; // Feb 31 lands in March
  };
  if (written) return inYear(Number(written));
  const middle = new Date(from).getUTCFullYear();
  let nearest = null;
  for (let year = middle - 8; year <= middle + 8; year++) { // Feb 29 can be eight years away
    const date = inYear(year);
    if (!date || date - from > aheadDays * DAY) continue;
    if (!nearest || Math.abs(date - from) <= Math.abs(nearest - from)) nearest = date;
  }
  return nearest;
}

module.exports = { dateNear };
