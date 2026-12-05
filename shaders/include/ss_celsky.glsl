#ifndef SS_CELSKY_GLSL
#define SS_CELSKY_GLSL

// ============================================================
// 解析日月圆盘（只画不擦，恢复 v1.8.0 的形状）
//
// 这里只管把圆盘画上去；"全时段都是圆的"由源头保证：
// gbuffers_skytextured 对太阳/月亮四边形是无条件 discard —— 没有任何
// 时间/仰角分支，白天、黄昏、深夜每一帧都在丢，所以天空里从来不会
// 露出原版方块，圆盘任何时候都是这里画的这个圆。
// （1.7.x 那套擦除圈才是有条件的，晚上不擦，太阳就又露出方形。）
//
// v1.9.0 曾把圆盘改成"角半径"定义，v1.9.1 按你的反馈整体回退：
// 恢复 cos 阈值版（cos 3.34°）的原参数与羽化。
//
// 依赖（由 final.fsh 提供）：ssProjectToScreen（ss_atmosphere.glsl）
// ============================================================

// 照 Complementary GetHorizonFactor：天体仰角 +0.10 以上为 1，-0.10 以下为 0
float ssCelHorizonFactor(float elev) {
    float h = clamp((elev + 0.10) * 10.0, 0.0, 1.0);
    h = h * h;
    return h * h * (3.0 - 2.0 * h);
}

// 圆盘 + 光环，直接叠加到天空上。
// phase >= 0 → 按椭圆明暗界线挖月相（0 满月 … 4 新月 … 7 盈凸）
vec3 ssCelestialBody(vec3 color, vec3 vW, vec3 lightW, vec2 uv, vec2 texel, mat4 proj,
                     vec3 discColor, float cosEdge, float haloAmount,
                     float celElevW, int phase) {
    if (celElevW < -0.55) return color;      // 掉到地平线以下很深，彻底收工

    float hf = ssCelHorizonFactor(celElevW);
    float cosA = dot(normalize(vW), normalize(lightW));

    // 圆盘：cos 线性 0→1，再用 smoothstep 柔化边缘，避免锯齿硬边
    float u = clamp((cosA - cosEdge) / max(1.0 - cosEdge, 1.0e-7), 0.0, 1.0);
    u = u * u * (3.0 - 2.0 * u);

    float halo = pow(clamp(cosA, 0.0, 1.0), 260.0) * haloAmount;

    float phaseMask = 1.0;
    if (phase >= 0 && phase <= 7) {
        vec3 d = normalize(lightW);
        vec2 cUV = ssProjectToScreen(d, proj);
        vec3 axis = normalize(cross(d, abs(d.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
        vec3 discEdge = normalize(d * cosEdge + axis * sin(max(cosEdge, 1.0e-4)));
        float rDisc = length((ssProjectToScreen(discEdge, proj) - cUV) / texel);

        // 亮面比例：0 满月 → 4 新月 → 7 盈凸
        float lit = 1.0 - (phase <= 4 ? float(phase) : float(8 - phase)) * 0.25;
        if (lit < 0.99 && rDisc > 0.5) {
            vec2 sp = (uv - cUV) / (texel * max(rDisc, 1.0));
            float sgn = (phase > 4) ? -1.0 : 1.0;      // 亏月 / 盈月换边
            float kk = 1.0 - 2.0 * lit;                // -1 全亮 … +1 全暗
            float edge = kk * sqrt(max(1.0 - min(sp.y * sp.y, 1.0), 0.0));
            phaseMask = smoothstep(0.0, 0.16, sp.x * sgn - edge);
            phaseMask = mix(1.0, phaseMask, smoothstep(0.02, 0.20, 1.0 - lit));
        }
    }

    return color + discColor * (u * hf * phaseMask) + discColor * (halo * hf);
}

#endif
