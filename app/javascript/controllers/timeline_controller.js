import { Controller } from '@hotwired/stimulus'

// Works a recipe's steps back from a ready time. A step that takes clock time
// opens with its duration as inline code:
//   `10 min`, `1½ h`  takes that long
//   `~5 h`            about that long
//   `75–90 min`       a range, planned at the top of it
//   `6 h+`            at least that long, so it can start the night before
//   `≤ 1½ h`          a hold that can last up to that long; planned at half,
//                     so the steps before it can run early or late
//   `+1 h`            happens that far into the previous timed step
// A step without one happens alongside the previous timed step.
const STORAGE_KEY = 'esophagus.readyAt'
// The chip grammar, one with app/models/timing_chip.rb: the cases both must
// read the same way are in test/fixtures/files/timing_chips.json.
const BOUND = /^\s*(?:\d+(?:\.\d+)?\s*[½¼¾⅓⅔]?|[½¼¾⅓⅔])\s*$/
const FRACTIONS = { '½': 0.5, '¼': 0.25, '¾': 0.75, '⅓': 1 / 3, '⅔': 2 / 3 }
const TERM = /(?=[\d½¼¾⅓⅔])(\d+(?:\.\d+)?)?\s*([½¼¾⅓⅔])?\s*(h|hrs?|hours?|m|mins?|minutes?)(?![A-Za-z])/g
const MINUTE = 60 * 1000

export default class extends Controller {
  static targets = ['readyAt', 'summary']

  // Also runs after a Turbo morph, which drops the step labels and resets the input
  connect() {
    try {
      const saved = localStorage.getItem(STORAGE_KEY)
      if (saved) this.readyAtTarget.value = saved
    } catch {}
    this.render()
  }

  refresh() {
    this.connect()
  }

  change() {
    try { localStorage.setItem(STORAGE_KEY, this.readyAtTarget.value) } catch {}
    this.render()
  }

  render() {
    const [hours, minutes] = (this.readyAtTarget.value || '17:30').split(':').map(Number)
    const ready = new Date()
    ready.setHours(hours, minutes, 0, 0)

    const steps = this.plan()
    const total = steps.reduce((sum, step) => Math.max(sum, step.consumes ? step.start + step.planned : 0), 0)
    const base = ready.getTime() - total * MINUTE

    // Steps before the first timed one (prep) wait here for the start time
    const leading = []
    let started = false
    let parentLabel = null
    for (const step of steps) {
      let label
      if (step.kind === 'alongside') {
        if (!started) leading.push(step)
        label = parentLabel
      } else {
        const at = new Date(base + step.start * MINUTE)
        if (step.kind === 'minimum' && this.beforeDawn(at, ready)) {
          label = 'Night before'
        } else if (step.kind === 'hold') {
          const end = new Date(at.getTime() + step.planned * MINUTE)
          const from = this.when(new Date(end.getTime() - step.minutes * MINUTE), ready)
          const to = this.clock(end)
          const suffix = to.match(/\s?[AP]M$/i)?.[0]
          label = `${suffix && from.endsWith(suffix) ? from.slice(0, -suffix.length) : from}–${to}`
        } else {
          label = this.when(at, ready)
        }
        if (!started) {
          const start = label === 'Night before' ? label : this.when(at, ready)
          for (const prep of leading) this.label(prep.element, start)
          started = true
        }
        if (step.consumes) parentLabel = label
      }
      this.label(step.element, label)
    }

    const labels = steps.map((step) => this.labelOf(step.element)).filter(Boolean)
    const first = labels[0]
    const firstClock = labels.find((label) => label !== 'Night before')
    const [, day, clock] = first?.match(/^(Day before|\d+ days before), (.*)$/) || []
    this.summaryTarget.textContent =
      !first ? ''
        : first === 'Night before' ? (firstClock ? `Start the night before, then at ${firstClock}` : 'Start the night before')
          : day ? `Start ${day === 'Day before' ? 'the day before' : day} at ${clock}`
            : `Start at ${first}`
  }

  // Minutes from the first step, for each step in the directions
  plan() {
    const steps = []
    let elapsed = 0
    let lastStart = 0
    for (const element of this.element.querySelectorAll('.lexxy-content > ol:first-of-type > li')) {
      const opening = [...element.childNodes].find((node) =>
        node.nodeType === Node.ELEMENT_NODE ? !node.classList.contains('step-time') : node.textContent.trim()
      )
      const parsed = opening?.nodeName === 'CODE' && this.parse(opening.textContent)
      if (!parsed) {
        steps.push({ element, kind: 'alongside' })
      } else if (parsed.kind === 'offset') {
        steps.push({ element, kind: 'offset', start: lastStart + parsed.minutes })
      } else {
        const planned = parsed.kind === 'hold' ? parsed.minutes / 2 : parsed.minutes
        steps.push({ element, ...parsed, start: elapsed, planned, consumes: true })
        lastStart = elapsed
        elapsed += planned
      }
    }
    return steps
  }

  parse(text) {
    let source = text.trim()
    let kind = 'duration'
    if (source.startsWith('+')) { kind = 'offset'; source = source.slice(1) }
    else if (/^(≤|<=)/.test(source)) { kind = 'hold'; source = source.replace(/^(≤|<=)/, '') }
    else if (source.endsWith('+')) { kind = 'minimum'; source = source.slice(0, -1) }
    source = source.replace(/^~/, '')

    // Nothing may be left over, and a range reads as its upper end
    const dash = source.search(/[–-]/)
    const lower = dash < 0 ? source : source.slice(0, dash)
    if (dash >= 0 && !BOUND.test(lower) && this.minutesIn(lower) === null) return null
    const minutes = this.minutesIn(dash < 0 ? lower : source.slice(dash + 1))
    return minutes === null ? null : { kind, minutes }
  }

  // Zero terms count for nothing, so "1 h 0 min" is an hour and "0 min" no chip
  minutesIn(text) {
    let minutes = 0
    let terms = 0
    const rest = text.replace(TERM, (_, whole, fraction, unit) => {
      const amount = Number(whole || 0) + (FRACTIONS[fraction] || 0)
      minutes += unit.startsWith('h') ? amount * 60 : amount
      if (amount > 0) terms++
      return ''
    })
    return terms && !rest.trim() ? minutes : null
  }

  // The evening before the ready day, or early the same morning
  beforeDawn(at, ready) {
    const days = this.daysBefore(at, ready)
    return days === 1 || (days === 0 && at.getHours() < 7)
  }

  daysBefore(date, ready) {
    return Math.round((new Date(ready).setHours(0, 0, 0, 0) - new Date(date).setHours(0, 0, 0, 0)) / (24 * 60 * MINUTE))
  }

  // A clock time, with the day when it falls before the ready day
  when(date, ready) {
    const days = this.daysBefore(date, ready)
    if (days <= 0) return this.clock(date)
    return `${days === 1 ? 'Day before' : `${days} days before`}, ${this.clock(date)}`
  }

  clock(date) {
    return date.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })
  }

  label(element, text) {
    let label = element.querySelector(':scope > .step-time')
    if (!label) {
      label = document.createElement('span')
      label.className = 'step-time'
      element.prepend(label)
    }
    label.textContent = text || ''
  }

  labelOf(element) {
    return element.querySelector(':scope > .step-time')?.textContent
  }
}
