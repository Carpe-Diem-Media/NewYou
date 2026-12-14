const DiscoverySearch = {
  mounted() {
    const root = this.el
    const query = root.querySelector("[data-query]")
    const sort = root.querySelector("[data-sort]")
    const results = root.querySelector("[data-results]")
    const items = [...root.querySelectorAll("[data-item]")]
    const count = root.querySelector("[data-count]")
    const empty = root.querySelector("[data-empty]")
    const pageLabel = root.querySelector("[data-page]")
    const prev = root.querySelector("[data-prev]")
    const next = root.querySelector("[data-next]")
    let page = 1
    const render = () => {
      const topic = root.querySelector('input[name="discovery-topic"]:checked').value
      const term = query.value.trim().toLowerCase()
      const matches = items.filter(
        (item) =>
          (topic === "all" || item.dataset.topic === topic) && item.textContent.toLowerCase().includes(term),
      )
      if (sort.value === "az") matches.sort((a, b) => a.dataset.title.localeCompare(b.dataset.title))
      const pages = Math.max(1, Math.ceil(matches.length / 3))
      page = Math.min(page, pages)
      items.forEach((item) => {
        item.hidden = true
      })
      matches.forEach((item, index) => {
        results.append(item)
        item.hidden = index < (page - 1) * 3 || index >= page * 3
      })
      count.textContent = `${matches.length} ${matches.length === 1 ? "result" : "results"}`
      empty.hidden = matches.length !== 0
      pageLabel.textContent = `Page ${page} of ${pages}`
      prev.disabled = page === 1
      next.disabled = page === pages
    }
    const resetPage = () => {
      page = 1
      render()
    }
    query.addEventListener("input", resetPage)
    sort.addEventListener("change", resetPage)
    root
      .querySelectorAll('input[name="discovery-topic"]')
      .forEach((input) => input.addEventListener("change", resetPage))
    root.querySelector("[data-clear]").addEventListener("click", () => {
      query.value = ""
      sort.value = "newest"
      root.querySelector('input[value="all"]').checked = true
      resetPage()
    })
    prev.addEventListener("click", () => {
      page--
      render()
    })
    next.addEventListener("click", () => {
      page++
      render()
    })
    render()
  },
}

const DiscoveryCarousel = {
  mounted() {
    const track = this.el.querySelector("[data-track]")
    const scroll = (direction) =>
      track.scrollBy({
        left: direction * track.clientWidth * 0.8,
        behavior: matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth",
      })
    this.el.querySelector("[data-back]").addEventListener("click", () => scroll(-1))
    this.el.querySelector("[data-forward]").addEventListener("click", () => scroll(1))
  },
}

export default { DiscoverySearch, DiscoveryCarousel }
