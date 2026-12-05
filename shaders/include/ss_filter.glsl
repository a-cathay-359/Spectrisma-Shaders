// ============================================================
// Spectrisma Shaders v1.1 - 色彩滤镜系统（全档位通用）
// 顺序：色调映射 -> 滤镜 -> 玩家滑块
// ============================================================
#ifndef SS_FILTER_GLSL
#define SS_FILTER_GLSL

#include "/include/ss_utils.glsl"

#ifndef EXPOSURE
    #define EXPOSURE 1.0
#endif
#ifndef SATURATION
    #define SATURATION 1.0
#endif
#ifndef CONTRAST
    #define CONTRAST 1.0
#endif

vec3 filterNone(vec3 c) {
    return c;
}

vec3 filterVivid(vec3 c) {
    c = ssSaturation(c, 1.32);
    c *= 1.06;
    float greenBias = smoothstep(0.0, 0.30, c.g - max(c.r, c.b));
    c.g *= mix(1.0, 1.12, greenBias);
    float blueBias = smoothstep(0.0, 0.30, c.b - max(c.r, c.g));
    c.b *= mix(1.0, 1.10, blueBias);
    return c;
}

vec3 filterRealistic(vec3 c) {
    c *= vec3(1.00, 0.97, 1.06);
    c = ssSCurve(c, 0.38);
    c = ssSaturation(c, 0.90);
    return c;
}

vec3 filterCold(vec3 c) {
    c *= vec3(0.92, 0.99, 1.12);
    c = ssSCurve(c, 0.15);
    c = ssSaturation(c, 0.95);
    return c;
}

vec3 filterWarm(vec3 c) {
    c *= vec3(1.12, 1.00, 0.88);
    c = ssSCurve(c, 0.15);
    c = ssSaturation(c, 0.97);
    return c;
}

vec3 filterAnime(vec3 c) {
    c = ssSaturation(c, 1.55);
    c = ssSCurve(c, 0.55);
    float l = ssLuma(c);
    vec3 shadowTint = vec3(0.46, 0.40, 0.72);
    c = mix(shadowTint, c, smoothstep(0.05, 0.55, l));
    c = mix(c, vec3(1.0), 0.04);
    return c;
}

vec3 ssApplyFilter(vec3 c) {
#if FILTER == 1
    return filterVivid(c);
#elif FILTER == 2
    return filterRealistic(c);
#elif FILTER == 3
    return filterCold(c);
#elif FILTER == 4
    return filterWarm(c);
#elif FILTER == 5
    return filterAnime(c);
#else
    return filterNone(c);
#endif
}

vec3 ssUserAdjust(vec3 c) {
    c *= EXPOSURE;
    c = ssSaturation(c, SATURATION);
    c = ssSCurve(c, clamp(CONTRAST - 1.0, 0.0, 1.0));
    return c;
}

// 【v1.7.6】软肩：knee 以上用有理函数压向 top（渐近，永不到顶），
// 保证高光区永远还有梯度 —— 以前那版是 hi²/(hi+D)，等价于把 c 减去一个常数，
// 值越大照样往 1 冲，结果浅色方块、白混凝土、石英的成片面就是一片死白。
// 现在 knee=0.62、top=0.96：任何亮度最终都落在 0.96 以下，且每 0.1 的输入差
// 都还能看出 0.02~0.03 的差别，浅色建筑的受光面能看出结构而不是一整块白。
vec3 ssShoulder(vec3 c, float knee, float top) {
    float L = max(top - knee, 1.0e-4);
    vec3 x = max(c - knee, 0.0);
    vec3 y = knee + L * x / (x + L);
    // 必须 min：x=0 时有理式本身等于 knee，直接返回会把所有 knee 以下的
    // 暗部/中间调整体抬到 knee（上一版就是漏了这一步，整屏冲成奶白）。
    return min(c, y);
}

// 旧接口保留（其它地方若引用到不会断）
vec3 ssSoftHighlight(vec3 c) {
    return ssShoulder(c, 0.62, 0.96);
}

vec3 ssToneMap(vec3 c) {
#ifdef SS_ENABLE_ACES
    // ACES 本身在大值处会糊成 0.97 以上的平台，再补一道 0.80→0.97 的软肩
    return ssShoulder(ssACES(c * 0.98), 0.80, 0.97);
#else
    return ssShoulder(c, 0.62, 0.96);
#endif
}

#endif
