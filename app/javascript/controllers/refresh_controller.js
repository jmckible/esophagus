import { Controller } from "@hotwired/stimulus"

// Refreshes the page every few seconds while the server works, as a morph so
// nothing jumps. Stops once the element leaves the page. Turbo's own refresh
// skips a tick while any visit is under way: a bare Turbo.visit here would
// cancel a slow refresh, or the click that leaves the page.
export default class extends Controller {
  static values = { every: { type: Number, default: 2000 } }

  connect() {
    this.timer = setInterval(() => Turbo.session.refresh(document.baseURI), this.everyValue)
  }

  disconnect() {
    clearInterval(this.timer)
  }
}
