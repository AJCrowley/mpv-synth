// Blurs the video behind the osc-simplified control box. Loaded and driven by
// scripts/osc-simplified.lua, which sets the parameters below; it does nothing on its own.
//
// Only the area behind the box is processed: it is copied into a small texture, blurred there, and
// blended back through a rounded rectangle matching the box. Nothing runs while the box is hidden.

//!PARAM ob_alpha
//!DESC opacity of the effect, following the box's fade (0 = off)
//!TYPE DYNAMIC float
0.0

//!PARAM ob_x
//!DESC left edge of the box, in pixels from the left of the video
//!TYPE DYNAMIC float
0.0

//!PARAM ob_y
//!DESC top edge of the box, in pixels from the top of the video
//!TYPE DYNAMIC float
0.0

//!PARAM ob_w
//!DESC width of the box in pixels
//!TYPE DYNAMIC float
1.0

//!PARAM ob_h
//!DESC height of the box in pixels
//!TYPE DYNAMIC float
1.0

//!PARAM ob_vw
//!DESC width of the visible video in pixels; anything else being drawn (a screenshot) is left alone
//!TYPE DYNAMIC float
0.0

//!PARAM ob_vh
//!DESC height of the visible video in pixels
//!TYPE DYNAMIC float
0.0

//!PARAM ob_radius
//!DESC corner radius in pixels
//!TYPE DYNAMIC float
0.0

//!PARAM ob_sigma
//!DESC blur strength (standard deviation) in pixels of the small texture
//!TYPE DYNAMIC float
4.0

//!PARAM ob_pad
//!DESC extra pixels sampled around the box
//!TYPE DYNAMIC float
0.0

//!PARAM ob_tw
//!DESC width of the small texture
//!TYPE DYNAMIC float
16.0

//!PARAM ob_th
//!DESC height of the small texture
//!TYPE DYNAMIC float
16.0

//!PARAM ob_bar_x
//!DESC 1 when there are black bars left and right of the video
//!TYPE DYNAMIC float
0.0

//!PARAM ob_bar_y
//!DESC 1 when there are black bars above and below the video
//!TYPE DYNAMIC float
0.0

//!HOOK OUTPUT
//!BIND HOOKED
//!SAVE OB_SMALL
//!WIDTH ob_tw
//!HEIGHT ob_th
//!WHEN ob_alpha 0 > HOOKED.w ob_vw 2 - > * HOOKED.w ob_vw 2 + < * HOOKED.h ob_vh 2 - > * HOOKED.h ob_vh 2 + < *
//!DESC osc blur (shrink)
vec4 hook() {
    vec2 span = vec2(ob_w, ob_h) + 2.0 * ob_pad;
    vec2 centre = vec2(ob_x, ob_y) - ob_pad + HOOKED_pos * span;
    vec2 cell = span / vec2(ob_tw, ob_th);
    vec4 sum = vec4(0.0);
    for (int j = 0; j < 4; j++) {
        for (int i = 0; i < 4; i++) {
            vec2 p = centre + (vec2(i, j) - 1.5) * 0.25 * cell;
            vec2 outside = step(p, vec2(0.0)) + step(HOOKED_size, p);
            float bar = max(outside.x * ob_bar_x, outside.y * ob_bar_y);
            sum += mix(HOOKED_tex(p * HOOKED_pt), vec4(0.0, 0.0, 0.0, 1.0), bar);
        }
    }
    return sum / 16.0;
}

//!HOOK OUTPUT
//!BIND OB_SMALL
//!SAVE OB_BLUR
//!WIDTH ob_tw
//!HEIGHT ob_th
//!WHEN ob_alpha 0 > HOOKED.w ob_vw 2 - > * HOOKED.w ob_vw 2 + < * HOOKED.h ob_vh 2 - > * HOOKED.h ob_vh 2 + < *
//!DESC osc blur (horizontal)
vec4 hook() {
    vec4 sum = vec4(0.0);
    float total = 0.0;
    for (int i = -12; i <= 12; i++) {
        float w = exp(-0.5 * float(i * i) / (ob_sigma * ob_sigma));
        sum += w * OB_SMALL_texOff(vec2(i, 0.0));
        total += w;
    }
    return sum / total;
}

//!HOOK OUTPUT
//!BIND OB_BLUR
//!SAVE OB_SMALL
//!WIDTH ob_tw
//!HEIGHT ob_th
//!WHEN ob_alpha 0 > HOOKED.w ob_vw 2 - > * HOOKED.w ob_vw 2 + < * HOOKED.h ob_vh 2 - > * HOOKED.h ob_vh 2 + < *
//!DESC osc blur (vertical)
vec4 hook() {
    vec4 sum = vec4(0.0);
    float total = 0.0;
    for (int i = -12; i <= 12; i++) {
        float w = exp(-0.5 * float(i * i) / (ob_sigma * ob_sigma));
        sum += w * OB_BLUR_texOff(vec2(0.0, i));
        total += w;
    }
    return sum / total;
}

//!HOOK OUTPUT
//!BIND HOOKED
//!BIND OB_SMALL
//!WHEN ob_alpha 0 > HOOKED.w ob_vw 2 - > * HOOKED.w ob_vw 2 + < * HOOKED.h ob_vh 2 - > * HOOKED.h ob_vh 2 + < *
//!DESC osc blur (blend)
vec4 hook() {
    vec4 color = HOOKED_texOff(0.0);
    vec2 size = vec2(ob_w, ob_h);
    vec2 p = HOOKED_pos * HOOKED_size - vec2(ob_x, ob_y); // from the box's top left corner
    vec2 q = abs(p - 0.5 * size) - 0.5 * size + ob_radius;
    float dist = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - ob_radius;
    float cover = clamp(0.5 - dist, 0.0, 1.0) * ob_alpha;
    if (cover <= 0.0)
        return color;
    return mix(color, OB_SMALL_tex((p + ob_pad) / (size + 2.0 * ob_pad)), cover);
}
