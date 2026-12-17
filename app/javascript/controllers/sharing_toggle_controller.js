import { Controller } from "@hotwired/stimulus"

// Shows/hides the share cards on the plant page. Purely a view toggle: it
// never changes whether a link is live, so it never touches the button label
// (the server renders that from the plant's share state).
// localStorage remembers an explicit open ("true") or closed ("false") choice;
// with no choice saved, the server's default applies (open when a link exists).
export default class extends Controller {
  static targets = ["cards"]
  static values = { plantId: Number }

  get storageKey() {
    return `sharing-enabled-${this.plantIdValue}`
  }

  connect() {
    const cards = this.cardsTarget
    const saved = localStorage.getItem(this.storageKey)
    // A Turbo cache restore brings back the DOM as we left it (display cleared,
    // dataset.collapsed set), so read both markers for the server/default state.
    const serverOpen = cards.style.display !== "none" && cards.dataset.collapsed !== "true"
    const open = saved === null ? serverOpen : saved === "true"

    cards.style.transition = ""
    cards.style.display = ""
    cards.style.overflow = "hidden"
    if (open) {
      this._applyOpen(cards)
    } else {
      this._applyCollapsed(cards)
    }
    // Enable transitions only after the initial state is painted.
    requestAnimationFrame(() => {
      cards.style.transition = "height 0.12s ease, opacity 0.12s ease, margin-top 0.12s ease, padding-top 0.12s ease, border-top-width 0.12s ease"
    })
  }

  disconnect() {
    this._clearPending(this.cardsTarget)
  }

  toggle(event) {
    event.preventDefault()
    const cards = this.cardsTarget
    const collapsed = cards.dataset.collapsed === "true"
    this._clearPending(cards)

    if (collapsed) {
      delete cards.dataset.collapsed
      cards.style.height = cards.scrollHeight + "px"
      cards.style.opacity = "1"
      cards.style.marginTop = ""
      cards.style.paddingTop = ""
      cards.style.borderTopWidth = ""
      this._pending = (e) => {
        if (e.target !== cards || e.propertyName !== "height") return
        this._clearPending(cards)
        cards.style.height = "auto"
      }
      cards.addEventListener("transitionend", this._pending)
    } else {
      cards.style.height = cards.scrollHeight + "px"
      cards.offsetHeight // force reflow so the collapse animates from the current height
      this._applyCollapsed(cards)
    }
    localStorage.setItem(this.storageKey, String(collapsed))
  }

  _applyOpen(cards) {
    delete cards.dataset.collapsed
    cards.style.height = "auto"
    cards.style.opacity = ""
    cards.style.marginTop = ""
    cards.style.paddingTop = ""
    cards.style.borderTopWidth = ""
  }

  _applyCollapsed(cards) {
    cards.dataset.collapsed = "true"
    cards.style.height = "0"
    cards.style.opacity = "0"
    cards.style.marginTop = "0"
    cards.style.paddingTop = "0"
    cards.style.borderTopWidth = "0"
  }

  _clearPending(cards) {
    if (this._pending) {
      cards.removeEventListener("transitionend", this._pending)
      this._pending = null
    }
  }
}
