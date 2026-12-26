import { Controller } from "@hotwired/stimulus"

// Unified view & density switcher on the plants index (and archive):
//   View mode: "gallery" (photo-first compact tiles, click-to-expand — default),
//              "cards"   (detailed cards with all info visible),
//              "list"    (high-density scannable rows, click-to-expand).
//   Density:   "compact" (more plants per screen — default) vs "comfortable".
// State lives as classes on <html> (plant-view-*, plant-density-*) so it survives
// turbo-frame reloads and applies consistently across all triple-rendered containers.
// Prefs persist per-device in localStorage.
const VIEW_KEY = "plant-index-view"
const DENSITY_KEY = "plant-index-density"
const VIEWS = ["gallery", "cards", "list"]

export default class extends Controller {
  static targets = ["galleryBtn", "cardsBtn", "listBtn", "densityBtn"]

  connect() {
    this._apply()
  }

  useGallery() {
    localStorage.setItem(VIEW_KEY, "gallery")
    this._apply()
  }

  useCards() {
    localStorage.setItem(VIEW_KEY, "cards")
    this._apply()
  }

  useList() {
    localStorage.setItem(VIEW_KEY, "list")
    this._apply()
  }

  toggleDensity() {
    const current = this._readDensity()
    localStorage.setItem(DENSITY_KEY, current === "compact" ? "comfortable" : "compact")
    this._apply()
  }

  _readView() {
    const saved = localStorage.getItem(VIEW_KEY)
    return VIEWS.includes(saved) ? saved : "gallery"
  }

  _readDensity() {
    return localStorage.getItem(DENSITY_KEY) === "comfortable" ? "comfortable" : "compact"
  }

  _apply() {
    const view = this._readView()
    const density = this._readDensity()
    const root = document.documentElement

    VIEWS.forEach(v => root.classList.toggle(`plant-view-${v}`, v === view))
    root.classList.toggle("plant-density-compact", density === "compact")
    root.classList.toggle("plant-density-comfortable", density === "comfortable")

    if (this.hasGalleryBtnTarget) this._press(this.galleryBtnTarget, view === "gallery")
    if (this.hasCardsBtnTarget) this._press(this.cardsBtnTarget, view === "cards")
    if (this.hasListBtnTarget) this._press(this.listBtnTarget, view === "list")

    if (this.hasDensityBtnTarget) {
      const compact = density === "compact"
      this._press(this.densityBtnTarget, compact)
      this.densityBtnTarget.title = compact
        ? this.densityBtnTarget.dataset.comfortableTitle
        : this.densityBtnTarget.dataset.compactTitle
    }
  }

  _press(btn, pressed) {
    btn.classList.toggle("active", pressed)
    btn.setAttribute("aria-pressed", String(pressed))
  }
}
