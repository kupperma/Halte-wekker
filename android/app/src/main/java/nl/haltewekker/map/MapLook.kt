package nl.haltewekker.map

/**
 * (0.20.0) The map's look by light and dark, as iOS's map follows the phone: OpenFreeMap's Liberty by day, its Dark
 * style at night (it was Liberty always: a bright map under a dark app). Same tiles, same host, no key.
 */
object MapLook {
    const val LIGHT = "https://tiles.openfreemap.org/styles/liberty"
    const val DARK = "https://tiles.openfreemap.org/styles/dark"
    fun url(dark: Boolean): String = if (dark) DARK else LIGHT
}
