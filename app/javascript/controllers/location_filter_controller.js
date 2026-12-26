import { Controller } from "@hotwired/stimulus"
import * as PlantSearch from "plant_search"

const PER_PAGE = 50
const TYPING_DELAY = 120

// Plants index search + filtering (issue #102). The header search box holds the whole query
// (see app/javascript/plant_search.js); every control — location/recipe buttons, sort buttons,
// "Hide watered plants", the snoozed link, saved searches — just rewrites that string, and the
// page is re-derived from it. Everything is client-side: the server renders every active plant.
//
// Runs as two instances (see controllers/CLAUDE.md): the header one owns the search box and
// buttons, the results-frame one owns the cards. Any instance edits the query via _setQuery,
// which dispatches `location-filter:apply`; the card-owning instance renders the whole page.
export default class extends Controller {
  static targets = [
    "filterButton", "recipeFilterButton", "buttonContainer", "recipeButtonContainer",
    "locationGroup", "recipeGroup", "resultsCount", "totalCount",
    "searchInput", "clearSearchBtn",
    "wateringGroup", "groupCount",
    "locationGroupsContainer", "recipeGroupsContainer", "wateringGroupsContainer",
    "paginationControls", "loadMoreBtn", "paginationInfo", "backToTop",
    "saveSearchContainer", "dueOnlyToggle", "snoozedToggle"
  ]
  static values = {
    displayMode: String,
    countTemplate: String,
    selectedTemplate: String,
    currentPage: { type: Number, default: 1 },
    showingTemplate: String,
    clearSearchLabel: { type: String, default: "Show All" }
  }

  connect() {
    this.visibleCount = 0
    if (!this._ownsCards()) return

    // Re-apply after a Turbo Stream replaces a plant card. Plants already on screen stay on
    // screen, so a card that stops matching (e.g. watered under is:due) still shows "Watered!".
    document.addEventListener("turbo:before-stream-render", this._handleStreamRender = (event) => {
      const originalRender = event.detail.render
      event.detail.render = (streamElement) => {
        originalRender(streamElement)
        this._render({ resetPage: false, keepVisible: true })
      }
    })

    document.addEventListener("location-filter:apply", this._handleApply = () => this._render())

    this._render()
  }

  disconnect() {
    clearTimeout(this._typingTimer)
    if (this._handleStreamRender) document.removeEventListener("turbo:before-stream-render", this._handleStreamRender)
    if (this._handleApply) document.removeEventListener("location-filter:apply", this._handleApply)
  }

  // ---- Actions: each one edits the query string ---------------------------------------------

  search() {
    clearTimeout(this._typingTimer)
    this._typingTimer = setTimeout(() => this._dispatchApply(), TYPING_DELAY)
  }

  submit(event) {
    event.preventDefault()
    clearTimeout(this._typingTimer)
    this._dispatchApply()
  }

  toggleFilter(event) {
    this._setQuery(PlantSearch.toggleFacet(this._query(), "location", event.currentTarget.dataset.locationName))
  }

  toggleRecipeFilter(event) {
    this._setQuery(PlantSearch.toggleFacet(this._query(), "recipe", event.currentTarget.dataset.recipeName))
  }

  // The 📍 line on a card: filter to just that location (or clear, if it already is).
  selectSingleLocation(event) {
    this._setQuery(PlantSearch.selectOnly(this._query(), "location", event.currentTarget.dataset.locationName))
  }

  clearLocationFilter() {
    this._setQuery(PlantSearch.clearFacet(this._query(), "location"))
  }

  clearRecipeFilter() {
    this._setQuery(PlantSearch.clearFacet(this._query(), "recipe"))
  }

  switchDisplayMode(event) {
    this._setQuery(PlantSearch.setDisplayMode(this._query(), event.currentTarget.dataset.mode))
  }

  toggleHideScheduled(event) {
    this._setQuery(PlantSearch.setDueOnly(this._query(), event.currentTarget.checked))
  }

  toggleSnoozed() {
    const query = this._query()
    this._setQuery(PlantSearch.setSnoozedShown(query, !PlantSearch.snoozedShown(query)))
  }

  loadSavedSearch(event) {
    event.preventDefault()
    this._setQuery(event.currentTarget.dataset.queryTerm || "")
  }

  clearSearch(event) {
    event.preventDefault()
    this._setQuery("")
  }

  // "/" jumps to the search box (unless already typing somewhere).
  focusSearch(event) {
    if (event.key !== "/" || event.ctrlKey || event.metaKey || event.altKey) return
    const el = event.target
    if (el.isContentEditable || ["INPUT", "TEXTAREA", "SELECT"].includes(el.tagName)) return
    const input = this._crossTarget("searchInput")
    if (!input) return
    event.preventDefault()
    input.focus()
    input.select()
  }

  loadMore() {
    this.currentPageValue += 1
    this.paginateVisibleCards()
  }

  scrollToTop() {
    const main = document.querySelector("main")
    if (main) main.scrollTo({ top: 0, behavior: "smooth" })
  }

  // ---- Query plumbing ------------------------------------------------------------------------

  _query() {
    return this._crossTarget("searchInput")?.value || ""
  }

  _setQuery(query) {
    const input = this._crossTarget("searchInput")
    if (input) input.value = query
    clearTimeout(this._typingTimer)
    this._dispatchApply()
  }

  _dispatchApply() {
    document.dispatchEvent(new CustomEvent("location-filter:apply"))
  }

  _ownsCards() {
    return this.hasWateringGroupsContainerTarget
  }

  // One search record per plant. The watering container holds every plant exactly once.
  _records() {
    const list = (json) => { try { return JSON.parse(json || "[]") } catch { return [] } }
    return Array.from(this.wateringGroupsContainerTarget.querySelectorAll(".plant-card[data-plant-id]")).map(card => ({
      id: card.dataset.plantId,
      name: card.dataset.name,
      uid: card.dataset.uid,
      location: card.dataset.locationName || "",
      recipes: list(card.dataset.recipeNames),
      groups: list(card.dataset.groups),
      pot: card.dataset.pot || "",
      status: card.dataset.status,
      snoozed: card.dataset.snoozed === "true",
      trackingState: card.dataset.trackingState || "untracked",
      needsBaseline: card.dataset.needsBaseline === "true",
      needsPhoto: card.dataset.needsPhoto === "true"
    }))
  }

  // Derives the whole page from the query: which cards show, display mode, button states and
  // counts, the toggles, the URL and the save-search form.
  _render({ resetPage = true, keepVisible = false } = {}) {
    if (!this._ownsCards()) return
    const query = this._query()
    const records = this._records()
    const match = PlantSearch.matcher(PlantSearch.parse(query))

    const visible = new Set(records.filter(match).map(p => p.id))
    if (keepVisible && this._visible) this._visible.forEach(id => visible.add(id))
    this._visible = visible
    this.visibleCount = records.filter(p => visible.has(p.id)).length

    if (resetPage) this.currentPageValue = 1
    let mode = PlantSearch.displayMode(query)
    if (mode === "recipe" && this.recipeGroupTargets.length === 0) mode = "watering"
    this.displayModeValue = mode

    this._applyVisibility()
    this._updateContainers()
    this._updateFilterButtons(query, records)
    this._updateControls(query)
    this._syncUrl(query)
    this.updateResultsCount()
  }

  _applyVisibility() {
    this.element.querySelectorAll(".plant-card[data-plant-id]").forEach(card => {
      const shown = this._visible.has(card.dataset.plantId)
      card.toggleAttribute("data-filter-hidden", !shown)
      card.style.display = shown ? "" : "none"
    })
    ;[...this.locationGroupTargets, ...this.recipeGroupTargets].forEach(group => {
      const any = group.querySelector(".plant-card:not([data-filter-hidden])")
      group.style.display = any ? "" : "none"
    })
    this.paginateVisibleCards()
  }

  _updateContainers() {
    const mode = this.displayModeValue
    if (this.hasLocationGroupsContainerTarget) this.locationGroupsContainerTarget.style.display = mode === "location" ? "" : "none"
    if (this.hasRecipeGroupsContainerTarget) this.recipeGroupsContainerTarget.style.display = mode === "recipe" ? "" : "none"
    this.wateringGroupsContainerTarget.style.display = mode === "watering" ? "" : "none"
    if (this.hasPaginationControlsTarget) this.paginationControlsTarget.style.display = mode === "watering" ? "" : "none"
    document.querySelectorAll(".sort-row button[data-mode]").forEach(btn => {
      btn.classList.toggle("active", btn.dataset.mode === mode)
    })
  }

  // Active state from the parsed query. Each button counts the plants it would match given the
  // rest of the query (its own facet removed), so unselected buttons don't all read 0.
  _updateFilterButtons(query, records) {
    const facets = [
      { facet: "location", buttons: this._crossTargets("filterButton"), container: this._crossTarget("buttonContainer"),
        name: b => b.dataset.locationName, has: (p, name) => (p.location || "").toLowerCase() === name.toLowerCase() },
      { facet: "recipe", buttons: this._crossTargets("recipeFilterButton"), container: this._crossTarget("recipeButtonContainer"),
        name: b => b.dataset.recipeName,
        has: (p, name) => (name ? p.recipes.some(r => r.toLowerCase() === name.toLowerCase()) : p.recipes.length === 0) }
    ]
    facets.forEach(({ facet, buttons, container, name, has }) => {
      if (buttons.length === 0) return
      const base = records.filter(PlantSearch.matcher(PlantSearch.parse(PlantSearch.clearFacet(query, facet))))
      const before = buttons.map(b => b.classList.contains("active")).join()
      buttons.forEach(button => {
        const n = name(button) || ""
        button.classList.toggle("active", PlantSearch.facetSelected(query, facet, n))
        const countEl = button.querySelector("[data-filter-count]")
        if (countEl) countEl.textContent = base.filter(p => has(p, n)).length
      })
      if (container && before !== buttons.map(b => b.classList.contains("active")).join()) {
        this._reorderButtons(container, buttons)
      }
    })
  }

  // Active buttons first, then by (unfiltered) plant count.
  _reorderButtons(container, buttons) {
    const count = b => parseInt(b.dataset.locationCount || b.dataset.recipeCount || "0")
    const sorted = buttons.slice().sort((a, b) => {
      const aActive = a.classList.contains("active") ? 0 : 1
      const bActive = b.classList.contains("active") ? 0 : 1
      return aActive - bActive || count(b) - count(a)
    })
    this.animateReorder(container, sorted)
  }

  _updateControls(query) {
    const hasQuery = query.trim().length > 0

    const clearBtn = this._crossTarget("clearSearchBtn")
    if (clearBtn) clearBtn.style.display = hasQuery ? "" : "none"

    const dueToggle = this._crossTarget("dueOnlyToggle")
    if (dueToggle) dueToggle.checked = PlantSearch.dueOnly(query)

    const snoozed = this._crossTarget("snoozedToggle")
    if (snoozed) {
      snoozed.textContent = PlantSearch.snoozedShown(query) ? snoozed.dataset.hideLabel : snoozed.dataset.showLabel
    }

    // A saved search is just the query string.
    const queryInput = document.getElementById("saved_search_query_term")
    if (queryInput) queryInput.value = query
    const saveContainer = this._crossTarget("saveSearchContainer")
    if (saveContainer) saveContainer.style.display = hasQuery ? "" : "none"
  }

  // ?search=<query> is the shareable state; legacy params are dropped once converted.
  _syncUrl(query) {
    const url = new URL(window.location.href)
    ;["q[name_or_location_name_cont]", "locations[]", "recipes[]", "display", "hide_scheduled", "show_snoozed"]
      .forEach(key => url.searchParams.delete(key))
    if (query.trim()) url.searchParams.set("search", query.trim())
    else url.searchParams.delete("search")
    if (url.href !== window.location.href) window.history.replaceState({}, "", url.toString())
  }

  // ---- Pagination, counts ------------------------------------------------------------------

  // Load-more reveal: currentPage counts how many batches of PER_PAGE are shown.
  paginateVisibleCards() {
    if (this.displayModeValue !== "watering") return
    if (!this.hasWateringGroupsContainerTarget) return

    const allCards = Array.from(this.wateringGroupsContainerTarget.querySelectorAll(".plant-card[data-plant-id]"))
    const visibleCards = allCards.filter(card => !card.hasAttribute("data-filter-hidden"))
    const total = visibleCards.length

    const totalPages = Math.max(1, Math.ceil(total / PER_PAGE))
    if (this.currentPageValue > totalPages) this.currentPageValue = totalPages
    const shown = Math.min(this.currentPageValue * PER_PAGE, total)

    visibleCards.forEach((card, index) => {
      card.style.display = index < shown ? "" : "none"
    })

    this.renderPaginationControls(total, shown)
    this.updateBackToTop()
  }

  renderPaginationControls(total, shown) {
    if (this.hasPaginationInfoTarget) {
      if (shown < total && this.hasShowingTemplateValue && this.showingTemplateValue) {
        this.paginationInfoTarget.textContent = this.showingTemplateValue
          .replace("__SHOWN__", shown)
          .replace("__TOTAL__", total)
      } else {
        this.paginationInfoTarget.textContent = ""
      }
    }

    if (this.hasLoadMoreBtnTarget) {
      this.loadMoreBtnTarget.style.display = shown < total ? "" : "none"
    }
  }

  // Show "Back to Top" only when the results actually overflow the scroll container.
  updateBackToTop() {
    if (!this.hasBackToTopTarget) return
    const main = document.querySelector("main")
    const scrollable = main && main.scrollHeight > main.clientHeight + 50
    this.backToTopTarget.style.display = scrollable ? "" : "none"
  }

  // Also called by plant-select whenever the selection changes.
  updateResultsCount() {
    if (!this._ownsCards() || !this.hasTotalCountTarget) return
    const totalCountEl = this.totalCountTarget
    const total = this.visibleCount

    // Multi-select mode: "Selected X out of N plants" (no Show All link).
    const selectController = this.application.getControllerForElementAndIdentifier(this.element, "plant-select")
    if (selectController && this.element.classList.contains("selection-mode")) {
      const selected = selectController.selected ? selectController.selected.size : 0
      totalCountEl.textContent = this.selectedTemplateValue
        .replace("__SELECTED__", selected)
        .replace("__TOTAL__", total)
      this.updateGroupCounts()
      return
    }

    // Normal: "Showing N Plants" with a "Show All" link when there's a query.
    totalCountEl.textContent = this.countTemplateValue.replace("__TOTAL__", total)
    if (this._query().trim()) {
      const link = document.createElement("a")
      link.href = "#"
      link.textContent = this.clearSearchLabelValue
      link.dataset.action = "click->location-filter#clearSearch"
      totalCountEl.appendChild(document.createTextNode(" - "))
      totalCountEl.appendChild(link)
    }

    this.updateGroupCounts()
    this.updateBackToTop()
  }

  updateGroupCounts() {
    this.groupCountTargets.forEach(countTarget => {
      const group = countTarget.closest('[data-location-filter-target="locationGroup"], [data-location-filter-target="recipeGroup"]')
      if (group) countTarget.textContent = group.querySelectorAll(".plant-card:not([data-filter-hidden])").length
    })
  }

  // ---- Helpers -----------------------------------------------------------------------------

  // Returns target from this controller instance, falling back to a document-wide lookup.
  // Used for cross-instance communication between the outer (header) and inner (turbo-frame) controllers.
  _crossTarget(name) {
    const hasKey = `has${name[0].toUpperCase()}${name.slice(1)}Target`
    return this[hasKey] ? this[`${name}Target`] : document.querySelector(`[data-location-filter-target="${name}"]`)
  }

  _crossTargets(name) {
    const hasKey = `has${name[0].toUpperCase()}${name.slice(1)}Target`
    return this[hasKey] ? this[`${name}Targets`] : Array.from(document.querySelectorAll(`[data-location-filter-target="${name}"]`))
  }

  animateReorder(container, sortedButtons) {
    // FLIP: capture initial positions
    const firstPositions = new Map()
    sortedButtons.forEach(btn => {
      firstPositions.set(btn, btn.getBoundingClientRect())
    })

    // Move buttons to sorted order (preserve .filter-actions at end)
    const actions = container.querySelector(".filter-actions")
    sortedButtons.forEach(btn => container.insertBefore(btn, actions))

    // FLIP: capture final positions and animate
    sortedButtons.forEach(btn => {
      const first = firstPositions.get(btn)
      const last = btn.getBoundingClientRect()
      const dx = first.left - last.left
      const dy = first.top - last.top

      if (dx === 0 && dy === 0) return

      btn.style.transition = "none"
      btn.style.transform = `translate(${dx}px, ${dy}px)`
      btn.offsetHeight // force reflow
      btn.style.transition = "transform 0.12s ease"
      btn.style.transform = ""
      btn.addEventListener("transitionend", () => {
        btn.style.transition = ""
      }, { once: true })
    })
  }
}
