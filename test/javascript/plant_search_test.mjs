// Plain-Node tests for the plants index query language (no JS runner in this app):
//   node test/javascript/plant_search_test.mjs
import { fileURLToPath } from "node:url"
const s = await import(fileURLToPath(new URL("../../app/javascript/plant_search.js", import.meta.url)))
const P = [
  { id: 1, name: "Golden Pothos", uid: 1, location: "Bedroom", recipes: ["Cactus Mix"], groups: ["Herbs"], pot: "6in terracotta", status: "needs_water", snoozed: false, trackingState: "tracking", needsBaseline: true },
  { id: 2, name: "Jade", uid: 22, location: "Living Room", recipes: [], groups: [], pot: "", status: "scheduled", snoozed: false, trackingState: "baselined", needsBaseline: false, needsPhoto: true },
  { id: 3, name: "Basil", uid: 90, location: "", recipes: ["Grow", "Cactus Mix"], groups: ["Herbs", "Kitchen"], pot: "", status: "normal", snoozed: false, trackingState: "untracked", needsBaseline: true },
  { id: 4, name: "Fern", uid: 4, location: "Bedroom", recipes: [], groups: [], pot: "", status: "needs_water", snoozed: true, trackingState: "untracked", needsBaseline: true },
]
const names = q => P.filter(s.matcher(s.parse(q))).map(p => p.name).join(", ")
const CASES = [
  ["", "Golden Pothos, Jade, Basil"],
  ["pothos", "Golden Pothos"],
  ["bedroom", "Golden Pothos"],
  ['"living room"', "Jade"],
  ["#90", "Basil"],
  ["-pothos", "Jade, Basil"],
  ["loc:bed", "Golden Pothos"],
  ["location:bedroom", "Golden Pothos"],
  ["loc=bed", ""],
  ['loc="living room"', "Jade"],
  ["loc:none", "Basil"],
  ["-loc:bedroom", "Jade, Basil"],
  ["r:cactus", "Golden Pothos, Basil"],
  ["recipe=grow", "Basil"],
  ["r:none", "Jade"],
  ["g:herbs", "Golden Pothos, Basil"],
  ["g:kitchen", "Basil"],
  ["pot:terra", "Golden Pothos"],
  ["uid>10", "Jade, Basil"],
  ["id:22", "Jade"],
  ["is:due", "Golden Pothos"],
  ["status:overdue", "Golden Pothos"],
  ["is:watered", "Basil"],
  ["is:scheduled", "Jade"],
  ["is:tracking", "Golden Pothos"],
  ["is:baselined", "Jade"],
  ["is:untracked", "Jade, Basil"],
  ["is:needs_baseline", "Golden Pothos, Basil"],
  ["is:needs_photo", "Jade"],
  ["-is:due", "Jade, Basil"],
  ["has:group", "Golden Pothos, Basil"],
  ["is:snoozed", "Fern"],
  ["include:snoozed", "Golden Pothos, Jade, Basil, Fern"],
  ["include:snoozed loc:bedroom", "Golden Pothos, Fern"],
  ["order:location", "Golden Pothos, Jade, Basil"],
  ["jade or basil", "Jade, Basil"],
  ["(loc:bedroom or loc:none) r:cactus", "Golden Pothos, Basil"],
  ["-(jade or basil)", "Golden Pothos"],
  ["foo:bar", ""],
  // half-typed
  ["loc:", "Golden Pothos, Jade, Basil"],
  ["jade or", "Jade"],
  ["(jade or basil", "Jade, Basil"],
  ["is:sn", "Golden Pothos, Jade, Basil"],
]
let fail = 0
for (const [q, want] of CASES) {
  const got = names(q)
  if (got !== want) { fail++; console.log(`FAIL ${JSON.stringify(q)}\n  want: ${want}\n  got:  ${got}`) }
}
const eq = (label, got, want) => { if (got !== want) { fail++; console.log(`FAIL ${label}\n  want: ${JSON.stringify(want)}\n  got:  ${JSON.stringify(got)}`) } }
// editing
eq("display default", s.displayMode("pothos"), "watering")
eq("display", s.displayMode("pothos order:location"), "location")
eq("display bad", s.displayMode("order:zzz"), "watering")
eq("setDisplay", s.setDisplayMode("pothos order:location", "recipe"), "pothos order:recipe")
eq("setDisplay default", s.setDisplayMode("pothos order:location", "watering"), "pothos")
eq("toggle add", s.toggleFacet("pothos", "location", "Bedroom"), "pothos loc=bedroom")
eq("toggle add 2", s.toggleFacet("pothos loc=bedroom", "location", "Living Room"), 'pothos (loc=bedroom or loc="living room")')
eq("toggle remove", s.toggleFacet('pothos (loc=bedroom or loc="living room")', "location", "Bedroom"), 'pothos loc="living room"')
eq("toggle remove typed", s.toggleFacet("loc:bed pothos", "location", "Bedroom"), "pothos")
eq("toggle none", s.toggleFacet("", "location", ""), "loc:none")
eq("toggle none off", s.toggleFacet("loc:none", "location", ""), "")
eq("toggle leaves or-joined alone", s.toggleFacet("loc:bedroom or jade", "location", "Bedroom"), "loc:bedroom or jade loc=bedroom")
eq("toggle leaves negated", s.toggleFacet("-loc:bedroom", "location", "Bedroom"), "-loc:bedroom loc=bedroom")
eq("selected", s.facetSelected("(loc:bed or loc:none)", "location", "Bedroom"), true)
eq("selected none", s.facetSelected("(loc:bed or loc:none)", "location", ""), true)
eq("not selected", s.facetSelected("(loc:bed or loc:none)", "location", "Living Room"), false)
eq("recipe selected", s.facetSelected("recipe=cactus mix", "recipe", "Cactus Mix"), false)
eq("recipe selected q", s.facetSelected('recipe="cactus mix"', "recipe", "Cactus Mix"), true)
eq("toggle recipe", s.toggleFacet("", "recipe", "Cactus Mix"), 'recipe="cactus mix"')
eq("selectOnly", s.selectOnly("(loc:a or loc:b) x", "location", "Bedroom"), "x loc=bedroom")
eq("selectOnly off", s.selectOnly("x loc=bedroom", "location", "Bedroom"), "x")
eq("clearFacet", s.clearFacet("x (loc:a or loc:b) r:c", "location"), "x r:c")
eq("due", s.dueOnly("x is:due"), true)
eq("due no", s.dueOnly("x -is:due"), false)
eq("setDue on", s.setDueOnly("x", true), "x is:due")
eq("setDue off", s.setDueOnly("x status:overdue y", false), "x y")
eq("snoozed", s.snoozedShown("x include:snoozed"), true)
eq("setSnoozed off", s.setSnoozedShown("x include:snoozed is:snoozed", false), "x")
eq("termFor", s.termFor("loc", 'A "b" (c)'), 'loc="a b (c)"')
eq("unclosed group not a facet", s.toggleFacet("(loc:a or loc:b", "location", "A"), "(loc:a or loc:b loc=a")
console.log(fail ? `${fail} failed` : "all passed")
if (fail) process.exit(1)
