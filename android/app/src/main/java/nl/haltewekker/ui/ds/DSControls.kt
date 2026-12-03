package nl.haltewekker.ui.ds

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.ProvideTextStyle
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import nl.haltewekker.ui.theme.DS
import nl.haltewekker.ui.theme.DSType

// (0.20.0) The controls iOS draws its own way, so Android draws them the same: a switch, a check, a text field, a chip,
// a slider and an alert. Each has the parameters of the Material part it replaces, so a screen swaps the name only.

/** Toggle: iOS's switch (51 × 31, the accent when on, a white knob with a soft shadow). */
@Composable
fun DSSwitch(checked: Boolean, onCheckedChange: ((Boolean) -> Unit)?, modifier: Modifier = Modifier, enabled: Boolean = true) {
    val c = DS.t
    val track by animateColorAsState(if (checked) c.accent else if (c.isDark) Color(0xFF3A3F45) else Color(0xFFE3E5E8), tween(200), label = "track")
    val x by animateDpAsState(if (checked) 22.dp else 2.dp, tween(200), label = "knob")
    Box(modifier.sizeIn(minWidth = DS.hit, minHeight = DS.hit)
        .then(if (onCheckedChange != null) Modifier.clickable(remember { MutableInteractionSource() }, indication = null, enabled = enabled,
            role = Role.Switch) { onCheckedChange(!checked) } else Modifier),
        contentAlignment = Alignment.Center) {
        Box(Modifier.width(51.dp).height(31.dp).clip(CircleShape).background(track).then(if (!enabled) Modifier.background(c.page.copy(alpha = 0.4f)) else Modifier)) {
            Box(Modifier.padding(start = x, top = 2.dp).size(27.dp).shadow(2.dp, CircleShape).clip(CircleShape).background(Color.White))
        }
    }
}

/** Check: a round tick (checkmark.circle.fill in the accent) or an empty ring, as iOS's list picks. */
@Composable
fun DSCheckbox(checked: Boolean, onCheckedChange: ((Boolean) -> Unit)?, modifier: Modifier = Modifier, enabled: Boolean = true) {
    val c = DS.t
    Box(modifier.size(DS.hit).then(if (onCheckedChange != null) Modifier.clickable(enabled = enabled, role = Role.Checkbox) { onCheckedChange(!checked) } else Modifier),
        contentAlignment = Alignment.Center) {
        if (checked) DS.Symbol("checkmark.circle.fill", size = 24.dp, tint = c.accentText)
        else Box(Modifier.size(22.dp).border(1.5.dp, c.legQuiet, CircleShape))
    }
}

/** A single pick in a list: the same round tick (iOS has no radio button). */
@Composable
fun DSRadio(selected: Boolean, onClick: (() -> Unit)?, modifier: Modifier = Modifier) =
    DSCheckbox(selected, onClick?.let { f -> { _: Boolean -> f() } }, modifier)

/**
 * Field: iOS's rounded text field (the third surface, no outline, the field radius), at least 44 dp. A Material
 * `label` becomes the placeholder (iOS fields have no floating label). `leading`: an SF Symbol name in front
 * ("magnifyingglass").
 */
@Composable
fun DSTextField(
    value: String, onValueChange: (String) -> Unit, modifier: Modifier = Modifier, label: (@Composable () -> Unit)? = null,
    placeholder: (@Composable () -> Unit)? = null, singleLine: Boolean = false, minLines: Int = 1, maxLines: Int = if (singleLine) 1 else Int.MAX_VALUE,
    keyboardOptions: KeyboardOptions = KeyboardOptions.Default, keyboardActions: KeyboardActions = KeyboardActions.Default,
    leadingIcon: (@Composable () -> Unit)? = null, trailingIcon: (@Composable () -> Unit)? = null, isError: Boolean = false,
    supportingText: (@Composable () -> Unit)? = null, enabled: Boolean = true, leading: String? = null,
    visualTransformation: VisualTransformation = VisualTransformation.None,
) {
    val c = DS.t
    Column(modifier, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        BasicTextField(value, onValueChange, Modifier.fillMaxWidth(), enabled = enabled, singleLine = singleLine, minLines = minLines, maxLines = maxLines,
            keyboardOptions = keyboardOptions, keyboardActions = keyboardActions, visualTransformation = visualTransformation,
            textStyle = DSType.body.copy(color = c.text), cursorBrush = SolidColor(c.accentText),
            decorationBox = { inner ->
                Row(Modifier.fillMaxWidth().heightIn(min = DS.hit).clip(RoundedCornerShape(12.dp))
                    .background(if (c.isDark) c.surface3 else c.surface3)
                    .then(if (isError) Modifier.border(1.dp, c.danger, RoundedCornerShape(12.dp)) else Modifier)
                    .padding(horizontal = 12.dp, vertical = 10.dp),
                    verticalAlignment = if (minLines > 1) Alignment.Top else Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    leading?.let { DS.Symbol(it, size = 18.dp, tint = c.secondary) }
                    leadingIcon?.let { CompositionLocalProvider(LocalContentColor provides c.secondary) { it() } }
                    Box(Modifier.weight(1f)) {
                        if (value.isEmpty()) (placeholder ?: label)?.let { p ->
                            CompositionLocalProvider(LocalContentColor provides c.legQuiet) { ProvideTextStyle(DSType.body.copy(color = c.legQuiet)) { p() } }
                        }
                        inner()
                    }
                    trailingIcon?.let { CompositionLocalProvider(LocalContentColor provides c.secondary) { it() } }
                }
            })
        supportingText?.let { s -> Box(Modifier.padding(horizontal = 12.dp)) {
            CompositionLocalProvider(LocalContentColor provides if (isError) c.danger else c.secondary) { ProvideTextStyle(DSType.footnote) { s() } }
        } }
    }
}

/** Chip: a capsule you pick (iOS's filter capsule): the accent filled with white words when picked, the third surface when not. */
@Composable
fun DSChip(selected: Boolean, onClick: () -> Unit, label: @Composable () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true,
           leadingIcon: (@Composable () -> Unit)? = null) {
    val c = DS.t
    val bg = if (selected) c.accent else c.surface3
    val fg = if (selected) Color.White else c.text
    Box(modifier.heightIn(min = DS.hit), contentAlignment = Alignment.Center) {
        Row(Modifier.heightIn(min = 36.dp).clip(CircleShape).background(bg)
            .clickable(enabled = enabled, role = Role.RadioButton, onClick = onClick).semantics { this.selected = selected }
            .padding(horizontal = 14.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            CompositionLocalProvider(LocalContentColor provides fg) {
                if (selected && leadingIcon == null) DS.Symbol("checkmark", size = 14.dp, tint = fg)
                leadingIcon?.invoke()
                ProvideTextStyle(DSType.subStrong.copy(color = fg)) { label() }
            }
        }
    }
}

/** Slider: iOS's (a thin track in the accent, a white round knob with a shadow). */
@Composable
fun DSSlider(value: Float, onValueChange: (Float) -> Unit, modifier: Modifier = Modifier, valueRange: ClosedFloatingPointRange<Float> = 0f..1f,
             steps: Int = 0, enabled: Boolean = true, onValueChangeFinished: (() -> Unit)? = null) {
    val c = DS.t
    val src = remember { MutableInteractionSource() }
    Slider(value, onValueChange, modifier.heightIn(min = DS.hit), enabled = enabled, valueRange = valueRange, steps = steps,
        onValueChangeFinished = onValueChangeFinished, interactionSource = src,
        colors = SliderDefaults.colors(activeTrackColor = c.accent, inactiveTrackColor = c.surface3, activeTickColor = Color.Transparent,
            inactiveTickColor = Color.Transparent, thumbColor = Color.White),
        thumb = { Box(Modifier.size(28.dp).shadow(3.dp, CircleShape).clip(CircleShape).background(Color.White)) },
        track = { st ->
            val f = ((st.value - st.valueRange.start) / (st.valueRange.endInclusive - st.valueRange.start)).coerceIn(0f, 1f)
            Box(Modifier.fillMaxWidth().height(4.dp).clip(CircleShape).background(c.surface3)) {
                Box(Modifier.fillMaxWidth(f).height(4.dp).clip(CircleShape).background(c.accent))
            }
        })
}

/**
 * Alert: iOS's alert, the same parameters as Material's AlertDialog: a 300 dp card, the title and text centred, the
 * buttons below a hairline, side by side (dismiss left, confirm right) or stacked when they don't fit. Long content
 * (a list, a field) scrolls inside it.
 */
@Composable
fun DSAlert(onDismissRequest: () -> Unit, confirmButton: @Composable () -> Unit, modifier: Modifier = Modifier,
            dismissButton: (@Composable () -> Unit)? = null, icon: (@Composable () -> Unit)? = null,
            title: (@Composable () -> Unit)? = null, text: (@Composable () -> Unit)? = null) {
    val c = DS.t
    Dialog(onDismissRequest, DialogProperties(usePlatformDefaultWidth = false)) {
        Column(modifier.padding(horizontal = 36.dp).widthIn(max = 340.dp).fillMaxWidth().shadow(16.dp, RoundedCornerShape(20.dp))
            .clip(RoundedCornerShape(20.dp)).background(c.surface)) {
            Column(Modifier.fillMaxWidth().weight(1f, fill = false).verticalScroll(rememberScrollState()).padding(start = 20.dp, end = 20.dp, top = 20.dp, bottom = 16.dp),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                icon?.let { CompositionLocalProvider(LocalContentColor provides c.accentText) { it() } }
                title?.let { ProvideTextStyle(DSType.headline.copy(color = c.text, textAlign = TextAlign.Center)) { CompositionLocalProvider(LocalContentColor provides c.text) { it() } } }
                text?.let { ProvideTextStyle(DSType.footnote.copy(color = c.text, textAlign = TextAlign.Center)) { CompositionLocalProvider(LocalContentColor provides c.text) { it() } } }
            }
            Box(Modifier.fillMaxWidth().height(0.5.dp).background(c.divider))
            ProvideTextStyle(DSType.body.copy(color = c.accentText)) {
                CompositionLocalProvider(LocalContentColor provides c.accentText) {
                    androidx.compose.foundation.layout.FlowRow(Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 2.dp),
                        horizontalArrangement = Arrangement.SpaceEvenly, verticalArrangement = Arrangement.Center) {
                        dismissButton?.let { Box(Modifier.heightIn(min = DS.hit).padding(horizontal = 2.dp), contentAlignment = Alignment.Center) { it() } }
                        Box(Modifier.heightIn(min = DS.hit).padding(horizontal = 2.dp), contentAlignment = Alignment.Center) { confirmButton() }
                    }
                }
            }
        }
    }
}

/** A text button in iOS's way: the accent words, no capsule, at least 44 dp; `strong` for the preferred one. */
@Composable
fun DSTextButton(onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true, danger: Boolean = false, strong: Boolean = false,
                 content: @Composable RowScope.() -> Unit) {
    val c = DS.t
    val fg = when { !enabled -> c.legQuiet; danger -> c.danger; else -> c.accentText }
    Row(modifier.sizeIn(minWidth = DS.hit, minHeight = DS.hit).clip(RoundedCornerShape(10.dp))
        .clickable(enabled = enabled, role = Role.Button, onClick = onClick).padding(horizontal = 10.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally)) {
        CompositionLocalProvider(LocalContentColor provides fg) {
            ProvideTextStyle((if (strong) DSType.bodyStrong else DSType.body).copy(color = fg, textAlign = TextAlign.Center)) { content() }
        }
    }
}

/** A group's rows (iOS's inset grouped list): the surface, the group radius, hairlines between rows from `DS.Divider`. */
@Composable
fun DSGroup(modifier: Modifier = Modifier, header: String? = null, footer: String? = null, content: @Composable ColumnScope.() -> Unit) {
    val c = DS.t
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        header?.let { Text(it.uppercase(), color = c.secondary, style = DSType.footnote, modifier = Modifier.padding(start = 16.dp, top = 8.dp)) }
        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(DS.groupRadius)).background(c.surface), content = content)
        footer?.let { Text(it, color = c.secondary, style = DSType.footnote, modifier = Modifier.padding(horizontal = 16.dp)) }
    }
}

/** For callers that keep LocalTextStyle (a Text inside a slot). */
internal val currentStyle @Composable get() = LocalTextStyle.current
