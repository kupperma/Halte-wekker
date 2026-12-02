---
name: school-design-rules
description: Nana's school design rules (BUas, Nov 2026). Use for ANY visual or UI design work in this repo — app screens, concepts, mockups, posters, PDFs, slides, artifacts — and when reviewing or critiquing a design. Covers the 10 principles of design, grids and the golden ratio, colour (psychology + theory, and the rule that every colour needs a reason), visual hierarchy, CTAs, QR codes and pop-ups.
---

# School design rules

The user's own design rules from school (BUas, "Design rules", 30/11/2026). Follow them in every design, and **say which rule drove each choice** when you explain a design. These sit on top of the app's own rules in `.superpowers/redesign/rules.md` and the tokens in `design/tokens.json`; when they seem to clash, keep the app tokens and explain how the rule is still met.

## 1. Principles of design (check all ten before you hand over)

| Principle | Check |
|---|---|
| **Balance** | Visual weight is spread so the layout feels stable (symmetric or asymmetric on purpose). |
| **Contrast** | Clear differences in colour, size, shape or value make things distinct and readable. |
| **Emphasis** | One focal point; the viewer sees what matters most first. |
| **Hierarchy** | Information ordered by importance via size, weight and placement, to guide scanning. |
| **Movement** | The eye follows a deliberate path (lines, edges, layout flow). |
| **Proportion & scale** | Size relationships between parts are intentional. |
| **Repetition & rhythm** | Consistent elements and spacing build familiarity and flow. |
| **Alignment & proximity** | Edges line up; related items are grouped. |
| **White space** | Open space around elements reduces clutter and improves legibility. |
| **Unity & variety** | Cohesive sameness balanced with enough contrast to stay engaging, never chaotic. |

## 2. Grid

You always need a grid / layout system. Pick its role by medium:

| | Poster | Magazine | Web & app |
|---|---|---|---|
| User behaviour | Scanning in passing | Focused reading & browsing | Active searching, scrolling & tapping |
| Purpose of the grid | Grab attention, guide hierarchy | Reading comfort, rhythm, balance across a spread | Predictability, structure, scalability |
| Relationship to rules | Often broken for dynamism | Followed for calm, varied per page | **Strictly followed** for consistency and responsiveness |
| Canvas | Fixed, single | Fixed, double-page spread | Infinite scroll, variable width |

- For this app (web & app column): follow the grid strictly — the 4/8 pt spacing scale and 16 pt edge in `design/tokens.json`.
- **Golden ratio (1 : 1.618)**: try to use it whenever you design something — e.g. split heights of map vs sheet, card proportions, type-scale steps, hero vs rest. State where you used it.

## 3. Colour

- **"I chose (colour) because I liked it" is illegal.** Every colour must have a stated reason: psychology (emotion), theory (structure/usability), or brand consistency.
- **Colour psychology** — what it does: instant first impression and trust; brand personality; market differentiation; cultural alignment.

| Colour | Associations |
|---|---|
| Red | Excitement, strength, love, energy |
| Orange | Confidence, success, bravery, sociability |
| Yellow | Creativity, happiness, warmth, cheer |
| Green | Nature, healing, freshness, quality |
| Blue | Trust, peace, loyalty, competence |
| Pink | Compassion, sincerity, sophistication, sweet |
| Purple | Royalty, luxury, spirituality, ambition |
| Brown | Dependable, rugged, trustworthy, simple |
| Black | Formality, drama, sophistication, security |
| White | Clean, simplicity, innocence, honest |

- **Colour theory** — what it does: visual harmony (primary, secondary and neutral tones in one palette, use the colour wheel: primary / secondary / tertiary, complementary pairs); clear hierarchy (contrast directs attention to key elements and CTAs); readability & accessibility (high legibility on screen and print — WCAG 4.5:1 text, 3:1 marks); brand consistency (a scalable system across touchpoints).

## 4. Visual hierarchy

| Factor | What it does |
|---|---|
| Size | Large elements draw the most attention. |
| Weight | Bold type separates titles from body text. |
| Colour | Bright accent colours draw attention. |
| Position | Upper-left comes first (reading direction). |
| White space | Space around an element isolates and emphasises it. |

## 5. CTA (call to action)

- **Do:** action-oriented labels that say what happens ("Take the 20:49", "Download the brochure (PDF)", "View the full collection").
- **Don't:** vague labels ("Click here", "Read more") — they say nothing, confuse screen readers and scanners, and lower click-through.
- Make links and buttons visually recognisable (colour, underline or button shape).
- In PDFs, include internal links (table of contents) and external links.

## 6. QR codes

- **Use for:** offline content (posters, packaging, events, screens seen from a distance); a bridge from offline to online (video, form, ticket); places with no phone service.
- **Don't use:** on a social post viewed on a phone/tablet, or in any digital product viewed on a device (PDFs are the exception).
- **Requirements:** at least 20 × 20 mm in print (bigger for viewing distance); dark code on a light, calm background; test it on your phone before printing/publishing; decide static vs dynamic (changeable target).

## 7. Pop-ups & overlays

- **Types:** functional (cookie settings, language or age selection); informative (extra context, enlarged images, pop-up video); conversion (newsletter sign-up, temporary discount codes).
- **Risks to avoid:** too many (triggers the instant click-away reflex); unfriendly on mobile (the × is hard to find — make close obvious and ≥ 44 pt); bad timing (never on page entry before the user has read anything).

## How to apply

1. Before designing, name the medium (poster / magazine / web & app) and pick the grid role from §2.
2. Choose colours with a written reason for each (§3). No "I liked it".
3. Lay out with the hierarchy factors (§4) and check the ten principles (§1).
4. Write CTAs per §5; use overlays only per §7.
5. When presenting, add a short "Rules used" list: which principles, the grid, where the golden ratio is, and the reason behind each colour.
