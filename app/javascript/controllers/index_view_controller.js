import { Controller } from "@hotwired/stimulus"

// Standardized Grid / List view switcher for resource index pages (Locations,
// Plant Groups, Tanks, Recipes, Recipe Sources, Recipe Batches, Sensors,
// Sensor Types, Zones). Persists choice per resource key in localStorage.
export default class extends Controller {
  static targets = ["gridBtn", "listBtn", "collection"]
  static values = {
    storageKey: { type: String, default: "resource-index-view" },
    defaultView: { type: String, default: "grid" }
  }

  connect() {
    this._apply()
  }

  useGrid() {
    localStorage.setItem(this.storageKeyValue, "grid")
    this._apply()
  }

  useList() {
    localStorage.setItem(this.storageKeyValue, "list")
    this._apply()
  }

  _readView() {
    const saved = localStorage.getItem(this.storageKeyValue)
    return saved === "list" || saved === "grid" ? saved : this.defaultViewValue
  }

  _apply() {
    const view = this._readView()
    const isList = view === "list"

    this.collectionTargets.forEach(el => {
      el.classList.toggle("is-list", isList)
      el.classList.toggle("is-grid", !isList)
    })

    if (this.hasGridBtnTarget) this._press(this.gridBtnTarget, !isList)
    if (this.hasListBtnTarget) this._press(this.listBtnTarget, isList)
  }

  _press(btn, pressed) {
    btn.classList.toggle("active", pressed)
    btn.setAttribute("aria-pressed", String(pressed))
  }
}
