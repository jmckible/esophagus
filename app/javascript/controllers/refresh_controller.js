import { Controller } from "@hotwired/stimulus"

// Refreshes the page every few seconds while the server works, as a morph so
// nothing jumps. Stops once the element leaves the page.
export default class extends Controller {
  static values = { every: { type: Number, default: 2000 } }

  connect() {
    this.timer = setInterval(() => Turbo.visit(window.location.href, { action: "replace" }), this.everyValue)
  }

  disconnect() {
    clearInterval(this.timer)
  }
}
