// Scryfall-style query language for the plants index (issue #102). The search box string is
// the single source of truth: filter buttons, sort buttons and toggles all rewrite tokens in
// it, and everything on the page is derived from parsing it.
//
//   pothos loc:bedroom -recipe:cactus (is:due or g:herbs) order:location
//
// Engine adapted from ~/.claude/skills/scryfall-search/templates/search.js; tokens also carry
// their [start, end) offsets in the query so clauses can be edited in place.
//
// A plant record (built from a card's data-* attributes by location_filter_controller):
//   { id, name, uid, location, recipes: [], groups: [], pot, status, snoozed, trackingState, needsBaseline, needsPhoto }
// status is the card urgency: "needs_water" | "scheduled" | "normal" (watered today).

export const DISPLAY_MODES = ["watering", "location", "recipe"]

const LOCATION_KEYS = ["l", "loc", "location"]
const RECIPE_KEYS = ["r", "recipe"]
const ORDER_KEYS = ["order", "sort", "display"]
const FLAG_KEYS = ["is", "has", "status"]
const DUE_FLAGS = ["due", "overdue", "needs_water"]

const str = v => (v == null ? "" : String(v))

// is:/has:/status: values. Unknown (or half-typed) values don't filter.
const FLAGS = {
  due: p => p.status === "needs_water",
  overdue: p => p.status === "needs_water",
  needs_water: p => p.status === "needs_water",
  scheduled: p => p.status === "scheduled",
  watered: p => p.status === "normal",
  snoozed: p => p.snoozed,
  tracking: p => p.trackingState === "tracking",
  baselined: p => p.trackingState === "baselined",
  untracked: p => p.trackingState !== "tracking",
  needs_baseline: p => !!p.needsBaseline,
  needs_photo: p => !!p.needsPhoto,
  location: p => !!p.location,
  recipe: p => p.recipes.length > 0,
  group: p => p.groups.length > 0,
  pot: p => !!p.pot,
  container: p => !!p.pot
}

const KEY_SPECS = {
  "n name": { type: "text", get: p => p.name },
  "l loc location": { type: "exact", get: p => p.location },
  "r recipe": { type: "list", get: p => p.recipes },
  "g group": { type: "list", get: p => p.groups },
  "pot container": { type: "text", get: p => p.pot },
  "uid id": { type: "number", get: p => p.uid },
  // Not filters: order: picks the display mode, include:snoozed un-hides snoozed plants.
  "order sort display": { test: () => true },
  "include": { test: () => true }
}

const KEYS = {}
Object.entries(KEY_SPECS).forEach(([names, spec]) => {
  names.split(/\s+/).forEach(n => { KEYS[n] = spec })
})

// Bare words search what the old search box did (name or location), plus the #uid.
const haystack = p => `${str(p.name)} #${str(p.uid)} ${str(p.location)}`.toLowerCase()

// Splits a query into terms, parens and "or". A key with no value yet (mid-typing "loc:") is
// dropped rather than matching nothing. Bare "and" is ignored; quote it to search the word.
export function tokenize(q) {
  const re = /(-?)\(|\)|(-?)(?:(\w+)(:|>=|<=|>|<|=))?(?:"([^"]*)"?|([^\s()]*))/g
  const out = []
  let m
  while ((m = re.exec(q))) {
    if (m[0] === "") { re.lastIndex++; continue }
    const pos = { start: m.index, end: m.index + m[0].length }
    if (m[0].slice(-1) === "(" && m[5] === undefined && m[6] === undefined) {
      out.push({ type: "(", neg: !!m[1], ...pos })
    } else if (m[0] === ")") {
      out.push({ type: ")", ...pos })
    } else {
      const quoted = m[5] !== undefined
      const val = (quoted ? m[5] : m[6] || "").toLowerCase()
      const key = (m[3] || "").toLowerCase()
      if (!key && !quoted && !m[2] && (val === "or" || val === "and")) {
        if (val === "or") out.push({ type: "or", ...pos })
      } else if (val !== "") {
        out.push({ type: "term", neg: !!m[2], key, op: m[4] || "", val, ...pos })
      }
    }
  }
  return out
}

// Terms side by side must all match; "or" binds looser; parens group. Unbalanced parens and a
// dangling "or" are forgiven so a half-typed query still filters sensibly.
export function parse(q) {
  const toks = tokenize(q || "")
  let pos = 0
  const parseOr = () => {
    let parts = [parseAnd()]
    while (pos < toks.length && toks[pos].type === "or") {
      pos++
      parts.push(parseAnd())
    }
    parts = parts.filter(p => p.and.length > 0)
    return parts.length === 1 ? parts[0] : { or: parts }
  }
  const parseAnd = () => {
    const parts = []
    while (pos < toks.length && toks[pos].type !== "or" && toks[pos].type !== ")") {
      const t = toks[pos++]
      if (t.type === "(") {
        const inner = parseOr()
        if (pos < toks.length && toks[pos].type === ")") pos++
        parts.push({ neg: t.neg, node: inner })
      } else {
        parts.push({ neg: t.neg, term: t })
      }
    }
    return { and: parts }
  }
  const top = []
  while (pos < toks.length) {
    top.push({ neg: false, node: parseOr() })
    if (pos < toks.length) pos++ // stray ")" or "or"
  }
  return { and: top }
}

const compare = (a, op, b) =>
  op === ">" ? a > b : op === "<" ? a < b : op === ">=" ? a >= b : op === "<=" ? a <= b : a === b

// Missing field values ('' / null / NaN) never match, so `-loc:bedroom` keeps unplaced plants.
const TYPES = {
  // ':' contains, '=' whole value.
  text: (v, t) => {
    const f = str(v).toLowerCase()
    if (!f) return false
    return t.op === "=" ? f === t.val : f.includes(t.val)
  },
  // Like text, but `none` matches a blank value.
  exact: (v, t) => (t.val === "none" ? !str(v) : TYPES.text(v, t)),
  // Any one value matching is enough; `none` matches an empty list.
  list: (v, t) => (t.val === "none" ? !(v || []).length : (v || []).some(x => TYPES.text(x, t))),
  number: (v, t) => {
    const n = parseFloat(t.val.replace(/^#/, ""))
    if (v === "" || v == null || isNaN(v) || isNaN(n)) return false
    return compare(+v, t.op === ":" ? "=" : t.op, n)
  }
}

function testTerm(plant, t) {
  if (!t.key) return haystack(plant).includes(t.val)
  if (FLAG_KEYS.includes(t.key)) {
    return Object.prototype.hasOwnProperty.call(FLAGS, t.val) ? !!FLAGS[t.val](plant) : true
  }
  const spec = KEYS[t.key]
  // Not a known key: treat "foo:bar" as plain text.
  if (!spec) return haystack(plant).includes(t.key + t.op + t.val)
  if (spec.test) return spec.test(plant, t)
  return TYPES[spec.type](spec.get(plant), t)
}

function matchesNode(plant, node) {
  if (node.or) return node.or.length === 0 || node.or.some(n => matchesNode(plant, n))
  return node.and.every(p => (p.node ? matchesNode(plant, p.node) : testTerm(plant, p.term)) !== p.neg)
}

function anyTerm(node, fn) {
  if (node.or) return node.or.some(n => anyTerm(n, fn))
  return node.and.some(p => (p.node ? anyTerm(p.node, fn) : fn(p.term)))
}

const mentionsSnoozed = ast =>
  anyTerm(ast, t => t.val === "snoozed" && (FLAG_KEYS.includes(t.key) || t.key === "include"))

// The plant filter for a parsed query. Snoozed plants stay hidden unless the query names them
// (is:snoozed, include:snoozed) — the old index excluded them by default too.
export function matcher(ast) {
  const showSnoozed = mentionsSnoozed(ast)
  return plant => (showSnoozed || !plant.snoozed) && matchesNode(plant, ast)
}

export const matches = (plant, query) => matcher(parse(query))(plant)

// Display mode from the last top-level order: term; unknown values fall back to watering.
export function displayMode(query) {
  const terms = topLevelTerms(tokenize(query || "")).filter(t => ORDER_KEYS.includes(t.key) && !t.neg)
  const mode = terms.length ? terms[terms.length - 1].val : "watering"
  return DISPLAY_MODES.includes(mode) ? mode : "watering"
}

// ---- Query editing (round-trip from the UI back into the string) ----------------------------

// The term that matches exactly `name` for a facet: loc=bedroom, loc="living room", loc:none.
export function termFor(key, name) {
  const lower = str(name).toLowerCase().replace(/"/g, "")
  if (!lower) return `${key}:none`
  return /[\s()]/.test(lower) ? `${key}="${lower}"` : `${key}=${lower}`
}

// Appends a term unless it's already there.
export function addTerm(query, term) {
  const q = str(query).trim()
  return ` ${q} `.includes(` ${term} `) ? q : q ? `${q} ${term}` : term
}

// Depth-0 tokens that aren't joined to a neighbour by "or" — i.e. clauses that are simply AND'd
// with the rest of the query, which is what the UI controls are allowed to edit.
function topLevelClauses(toks) {
  const clauses = []
  let depth = 0
  let group = null
  toks.forEach((t, i) => {
    if (t.type === "(") {
      if (depth === 0) group = { open: t, index: i, inner: [] }
      else group.inner.push(t)
      depth++
    } else if (t.type === ")") {
      if (depth === 0) return
      depth--
      if (depth === 0) {
        clauses.push({ ...group, close: t, start: group.open.start, end: t.end, last: i })
        group = null
      } else group.inner.push(t)
    } else if (depth > 0) {
      group.inner.push(t)
    } else if (t.type === "term") {
      clauses.push({ term: t, start: t.start, end: t.end, index: i, last: i })
    }
  })
  // An unclosed group runs to the end of the query.
  if (group) clauses.push({ ...group, start: group.open.start, end: toks[toks.length - 1].end, last: toks.length - 1 })
  const isOr = i => toks[i] && toks[i].type === "or"
  return clauses.filter(c => !isOr(c.index - 1) && !isOr(c.last + 1))
}

function topLevelTerms(toks) {
  return topLevelClauses(toks).filter(c => c.term).map(c => c.term)
}

const isFacetTerm = (t, keys) => t.type === "term" && !t.neg && keys.includes(t.key) && (t.op === ":" || t.op === "=")

// A facet clause is `loc=a` or `(loc=a or loc=b)` AND'd at the top level.
function facetClauses(query, keys) {
  return topLevelClauses(tokenize(query)).filter(c => {
    if (c.term) return isFacetTerm(c.term, keys)
    if (c.open.neg || !c.close) return false
    const terms = c.inner.filter(t => t.type !== "or")
    return terms.length > 0 && terms.every(t => isFacetTerm(t, keys))
  })
}

function facetTerms(query, keys) {
  return facetClauses(query, keys).flatMap(c => (c.term ? [c.term] : c.inner.filter(t => t.type === "term")))
}

function removeRanges(query, ranges) {
  let q = query
  ranges.sort((a, b) => b.start - a.start).forEach(r => { q = q.slice(0, r.start) + q.slice(r.end) })
  return q.replace(/\s+/g, " ").trim()
}

const facetKeys = facet => (facet === "location" ? LOCATION_KEYS : RECIPE_KEYS)
const facetEmitKey = facet => (facet === "location" ? "loc" : "recipe")

// Does a facet term select this location/recipe name? (loc:bed selects "Bedroom".)
function termSelects(t, facet, name) {
  const probe = { location: name || "", recipes: name ? [name] : [] }
  const spec = KEYS[facetEmitKey(facet)]
  return TYPES[spec.type](spec.get(probe), t)
}

// Is a filter button for `name` (blank = "none") active in the query?
export function facetSelected(query, facet, name) {
  return facetTerms(query, facetKeys(facet)).some(t => termSelects(t, facet, name))
}

// Rewrites the facet clause with the given raw term strings.
function setFacetTerms(query, facet, terms) {
  const q = removeRanges(query, facetClauses(query, facetKeys(facet)))
  if (terms.length === 0) return q
  const clause = terms.length === 1 ? terms[0] : `(${terms.join(" or ")})`
  return q ? `${q} ${clause}` : clause
}

const rawTerm = (query, t) => query.slice(t.start, t.end)

// Filter-button click: toggles `name` in the facet's OR clause, keeping any hand-typed terms.
export function toggleFacet(query, facet, name) {
  const q = str(query)
  const terms = facetTerms(q, facetKeys(facet))
  const hits = terms.filter(t => termSelects(t, facet, name))
  const kept = terms.filter(t => !hits.includes(t)).map(t => rawTerm(q, t))
  if (hits.length === 0) kept.push(termFor(facetEmitKey(facet), name))
  return setFacetTerms(q, facet, kept)
}

// Card location link: filter to just this one (or clear, if it already is).
export function selectOnly(query, facet, name) {
  const q = str(query)
  const terms = facetTerms(q, facetKeys(facet))
  const already = terms.length === 1 && termSelects(terms[0], facet, name)
  return setFacetTerms(q, facet, already ? [] : [termFor(facetEmitKey(facet), name)])
}

// Also used for filter-button counts: a button counts against the query minus its own facet,
// so it shows how many plants it would add rather than 0 for every unselected location.
export const clearFacet = (query, facet) => setFacetTerms(str(query), facet, [])

function removeTopLevel(query, pred) {
  return removeRanges(query, topLevelClauses(tokenize(query)).filter(c => c.term && pred(c.term)))
}

export function setDisplayMode(query, mode) {
  const q = removeTopLevel(str(query), t => ORDER_KEYS.includes(t.key))
  return mode === "watering" || !DISPLAY_MODES.includes(mode) ? q : addTerm(q, `order:${mode}`)
}

const isDueTerm = t => !t.neg && FLAG_KEYS.includes(t.key) && DUE_FLAGS.includes(t.val)

// "Hide watered plants" switch ⇄ is:due.
export const dueOnly = query => topLevelTerms(tokenize(str(query))).some(isDueTerm)

export function setDueOnly(query, on) {
  const q = removeTopLevel(str(query), isDueTerm)
  return on ? addTerm(q, "is:due") : q
}

const isSnoozeTerm = t => !t.neg && t.val === "snoozed" && (FLAG_KEYS.includes(t.key) || t.key === "include")

export const snoozedShown = query => mentionsSnoozed(parse(query))

export function setSnoozedShown(query, on) {
  const q = removeTopLevel(str(query), isSnoozeTerm)
  return on ? addTerm(q, "include:snoozed") : q
}
