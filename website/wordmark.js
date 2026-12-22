const wordmark = document.querySelector(".wordmark")
const hands = wordmark.querySelectorAll(".half")
const pick = wordmark.querySelector(".pick")
const reducedMotion = matchMedia("(prefers-reduced-motion: reduce)")
const emojis = ["love", "spark", "like", "grin"]
let next = 0

wordmark.addEventListener("click", () => {
  if (pick.getAnimations().length) return

  pick.src = `assets/${emojis[next]}.png`
  next = (next + 1) % emojis.length

  const still = reducedMotion.matches
  const timing = { duration: still ? 900 : 1340, easing: "ease-in-out" }
  const spread = still ? [.46, .46] : [0, -.03, .5, .46, .46, .46, .46, -.02, 0]
  hands.forEach((hand, index) => {
    const side = index === 0 ? -1 : 1
    hand.animate({ transform: spread.map(distance => `translateX(${side * distance}em)`) }, timing)
  })

  const reveal = still ? [{ opacity: 1 }, { opacity: 1 }] : [
    { offset: .13, opacity: 0, transform: "scale(.1)" },
    { offset: .27, opacity: 1, transform: "scale(1.05) rotate(4deg)" },
    { offset: .38, opacity: 1, transform: "none" },
    { offset: .7, opacity: 1, transform: "none" },
    { offset: .86, opacity: 0, transform: "translateY(-75%) scale(.5) rotate(-12deg)" },
  ]
  pick.animate(reveal, timing)
})
