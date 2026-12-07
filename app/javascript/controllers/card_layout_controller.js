import { Controller } from "@hotwired/stimulus"

// Card layout toggles on the plants toolbar.
// Desktop (>600px): column picker — Auto (by viewport width, the default) or
// a fixed 1–6 columns, stamped as html[data-plant-cols]. At 4+ columns the
// CSS switches cards to a compact tile (#, photo, water button).
// Mobile (≤600px):
//   1. Column count: 1-column stacked cards (default) vs a 2-column gallery.
//   2. Photo size while in 1-column: full-width hero (default) vs compact.
// State lives on <html> (data-plant-cols / plant-cols-2 / plant-img-compact)
// so it survives turbo-frame reloads of the results; prefs persist per-device
// in localStorage. The CSS in plants.sass scopes each to its viewport range.
const DESKTOP_COLS_KEY = "plant-desktop-columns"
const COLS_KEY = "plant-mobile-columns"
const IMG_KEY = "plant-mobile-image"

export default class extends Controller {
  static targets = ["colsBtn", "oneColBtn", "twoColBtn", "imgBtn"]

  connect() {
    this._apply()
  }

  useCols(event) {
    localStorage.setItem(DESKTOP_COLS_KEY, String(event.params.cols))
    this._apply()
  }

  useOneCol() {
    localStorage.setItem(COLS_KEY, "1")
    this._apply()
  }

  useTwoCol() {
    localStorage.setItem(COLS_KEY, "2")
    this._apply()
  }

  toggleImage() {
    const compact = localStorage.getItem(IMG_KEY) === "compact"
    localStorage.setItem(IMG_KEY, compact ? "full" : "compact")
    this._apply()
  }

  _apply() {
    const desktopCols = localStorage.getItem(DESKTOP_COLS_KEY) || "auto"
    const twoCols = localStorage.getItem(COLS_KEY) === "2"
    const compact = localStorage.getItem(IMG_KEY) === "compact"

    const root = document.documentElement
    root.classList.toggle("plant-cols-2", twoCols)
    root.classList.toggle("plant-img-compact", compact)
    if (desktopCols === "auto") {
      delete root.dataset.plantCols
    } else {
      root.dataset.plantCols = desktopCols
    }

    this.colsBtnTargets.forEach((btn) => {
      this._press(btn, btn.dataset.cardLayoutColsParam === desktopCols)
    })

    this._press(this.oneColBtnTarget, !twoCols)
    this._press(this.twoColBtnTarget, twoCols)
    if (this.hasImgBtnTarget) {
      this._press(this.imgBtnTarget, compact)
      this.imgBtnTarget.title = compact
        ? this.imgBtnTarget.dataset.fullTitle
        : this.imgBtnTarget.dataset.compactTitle
    }
  }

  _press(btn, pressed) {
    btn.classList.toggle("active", pressed)
    btn.setAttribute("aria-pressed", String(pressed))
  }
}
