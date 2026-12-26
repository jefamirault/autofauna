import { Controller } from "@hotwired/stimulus"

// Click-to-expand for plant cards in Gallery and List views.
// In Gallery view (default), tiles show only image + #uid + title until clicked.
// In List view, rows show a compact summary and expand to reveal full details.
// In Cards view, everything is already expanded so clicks navigate normally.
export default class extends Controller {
  static targets = ["expandBtn"]

  toggle(event) {
    // Allow Ctrl/Cmd/Shift/Alt/middle-click to open links in a new tab naturally.
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey || (event.button != null && event.button !== 0)) return
    // Let multi-select mode own clicks when active.
    if (this.element.closest(".selection-mode")) return
    // Detailed Cards view is always expanded — let links work normally.
    if (document.documentElement.classList.contains("plant-view-cards")) return

    const clickedExpandBtn = !!event.target.closest(".plant-card-expand-btn")
    if (!clickedExpandBtn) {
      // Never intercept clicks on water buttons, checkboxes, location filters, or inline action buttons.
      if (event.target.closest(".plant-card-water-wrap, .plant-card-select, .plant-card-location, .plant-card-open-link, .plant-card-expanded-actions, button, form, input, select")) {
        return
      }
      // In List view, clicking the plant title or thumbnail opens the plant directly;
      // clicking anywhere else on the row expands details.
      if (document.documentElement.classList.contains("plant-view-list") && event.target.closest(".plant-card-name a, .plant-card-graphic")) {
        return
      }
      // In Gallery view, once a tile is expanded, clicking its title opens the plant page.
      if (this.element.classList.contains("is-expanded") && event.target.closest(".plant-card-name a")) {
        return
      }
    }

    event.preventDefault()
    const expanded = this.element.classList.toggle("is-expanded")
    if (this.hasExpandBtnTarget) {
      this.expandBtnTarget.setAttribute("aria-expanded", String(expanded))
    }
  }
}
