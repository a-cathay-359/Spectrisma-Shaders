// ============================================================
// Spectrisma Shaders v1.3 - 大气 / 天空 / 体积云
//
// 云层是真体积云：从相机世界坐标出发，对 y∈[178,222] 的云层
// slab 做 raymarch。云固定在世界里，不会跟着镜头平移。
// ============================================================
#ifndef SS_ATMOSPHERE_GLSL
#define SS_ATMOSPHERE_GLSL

#include "/include/ss_utils.glsl"

// 原版天空色（Iris 提供，已按昼夜 / 天气算好）与月亮相位
uniform vec3 skyColor;
uniform int moonPhase;

// 把 view 空间方向投影到屏幕 UV；不可见时返回 x = -10
vec2 ssProjectToScreen(vec3 viewDir, mat4 proj) {
    vec4 c = proj * vec4(viewDir, 1.0);
    if (c.w <= 0.0) {
        return vec2(-10.0);
    }
    return c.xy / c.w * 0.5 + 0.5;
}

vec3 ssSkyGradient(vec3 viewDir, vec3 horizonColor, vec3 zenithColor, vec3 sunDir, vec3 sunColor) {
    float up = clamp(viewDir.y, 0.0, 1.0);
    vec3 col = mix(horizonColor, zenithColor, pow(up, 0.55));
    float sunAmount = max(dot(viewDir, sunDir), 0.0);
    col += sunColor * pow(sunAmount, 24.0) * 0.35;
    col += sunColor * pow(sunAmount, 4.0) * 0.06;
    return col;
}

// ---------------- 体积云（中 / 高配） ----------------
#ifdef SS_ENABLE_CLOUDS

// 云密度：横向 FBM 叠出云团形状，再用高度做上下软包络
// 只用两层噪声，控制每像素开销
float ssCloudDensity(vec3 wp, float t) {
    // 漂移必须同向、而且要慢。原来第二层写的是 -drift*1.7（反向漂移），
    // 两层一正一反互相推，云就在原地"翻搅"，看上去就是乱动
    vec2 drift = vec2(t * 0.0100, t * 0.0044);

    vec2 q1 = wp.xz * 0.0072 + drift;
    vec2 q2 = wp.xz * 0.0240 + drift * 1.35;

    float shape = ssFbm2(q1) * 0.72 + ssFbm2(q2) * 0.28;

    // 竖直包络：底部略平、顶部蓬松
    float h = clamp((wp.y - SS_CLOUD_BOTTOM) / (SS_CLOUD_TOP - SS_CLOUD_BOTTOM), 0.0, 1.0);
    float env = smoothstep(0.0, 0.26, h) * smoothstep(1.0, 0.52, h);

    float d = shape * env;
#if CLOUDS == 2
    // 浓密：阈值低，云铺得满
    return clamp((d - 0.40) * 2.6, 0.0, 1.0);
#else
    // 轻薄：阈值抬高，只留零散云团，天空透气
    return clamp((d - 0.56) * 3.0, 0.0, 1.0);
#endif
}

// 单次散射近似：往太阳方向再采一次密度，越厚越暗
float ssCloudLight(vec3 wp, vec3 sunDir, float t) {
    vec3 towardSun = wp + sunDir * 26.0;
    float shadowDensity = ssCloudDensity(towardSun, t);
    return clamp(1.0 - shadowDensity * 1.9, 0.0, 1.0);
}

vec3 ssVolumetricClouds(vec3 worldDir, vec3 camPos, vec3 sunDir, float t,
                        vec3 sunColor, vec3 ambientColor, out float transmittance) {
    transmittance = 1.0;
    // 只处理朝上的视线；接近地平线时淡出，避免出现一条硬边
    if (worldDir.y < 0.006) {
        return vec3(0.0);
    }
    float horizonFade = smoothstep(0.006, 0.075, worldDir.y);

    // ---- 1. 与云层 slab 求交 ----
    float tBottom = (SS_CLOUD_BOTTOM - camPos.y) / worldDir.y;
    float tTop    = (SS_CLOUD_TOP    - camPos.y) / worldDir.y;
    float tNear = max(min(tBottom, tTop), 0.0);
    float tFar  = max(max(tBottom, tTop), 0.0);

    if (tFar <= tNear) {
        return vec3(0.0);
    }
    // 太远的云步长会变粗，容易出摩尔纹，索性在 1400 格处淡出
    float marchEnd = min(tFar, tNear + 1400.0);

#ifdef SS_CLOUDS_HQ
    const int STEPS = 12;
#else
    const int STEPS = 8;
#endif

    float span = marchEnd - tNear;
    float stepLen = span / float(STEPS);
    // 抖动起点，避免出现层状条纹
    vec3 p = camPos + worldDir * (tNear + stepLen * ssHash2(gl_FragCoord.xy));

    vec3 acc = vec3(0.0);
    float trans = 1.0;

    for (int i = 0; i < STEPS; i++) {
        float dens = ssCloudDensity(p, t);
        if (dens > 0.003) {
            // 吸收系数按每单位距离算，远近距离观感一致
            // 轻薄档再压一档不透明度，避免糊成一片
#if CLOUDS == 2
            float ext = dens * stepLen * 0.040;
#else
            float ext = dens * stepLen * 0.026;
#endif
            float alpha = 1.0 - exp(-ext);

            // 很薄的边缘不参与光照计算，省一大笔开销
            float lit = 1.0;
            if (dens > 0.02) {
                lit = ssCloudLight(p, sunDir, t);
            }

            // 远处淡出：步长变粗后细节会糊成噪点，提前消隐
            float camDist = tNear + float(i) * stepLen;
            alpha *= (1.0 - smoothstep(900.0, 1400.0, camDist));

            // 受光面偏暖白，背光面偏冷灰
            vec3 col = sunColor * (0.10 + 0.90 * lit) + ambientColor * (0.30 + 0.25 * lit);

            // 边缘提亮：密度薄的边缘散射更强，出现银边
            col += sunColor * pow(1.0 - dens, 6.0) * 0.9 * lit;

            acc += col * alpha * trans;
            trans *= (1.0 - alpha);
            if (trans < 0.03) {
                break;
            }
        }
        p += worldDir * stepLen;
    }

    // 整层在接近地平线时整体淡出
    acc *= horizonFade;
    trans = mix(1.0, trans, horizonFade);
    transmittance = trans;
    return acc;
}
#endif


// 云形噪声（v1.8.0 重做）：三档频带 × 3 个八度
//
// 旧版 ssFbm2 的权重是 0.6 / 0.28 / 0.12 —— 全压在低频，结果是天上只有
// 几个巨大的软疙瘩，彼此贴在一起，看着就是"一坨一坨连成一片"。
// 这里把频带拆细：低频给大团轮廓、中频给主体、高频给边缘的碎须，
// 权重 0.30 / 0.45 / 0.25（越靠边缘细节越足，云才不会像棉花糖）。
// fine 用来随距离淡掉高频，远处的细碎边缘不会闪烁。
float ssCloudBand(vec2 p, float fine) {
    float wLow = 0.30;
    float wMid = 0.45;
    float wHigh = 0.25 * fine;
    return (ssNoise2(p * 0.5) * wLow
          + ssNoise2(p) * wMid
          + ssNoise2(p * 2.0) * wHigh) / (wLow + wMid + wHigh);
}

float ssCloudShape(vec2 p, float fine) {
    return ssCloudBand(p, fine) * 0.62
         + ssCloudBand(p * 2.0 + 7.3, fine) * 0.27
         + ssCloudBand(p * 4.1 + 13.9, fine) * 0.11;
}

// ---------------- 平面云（自写版，v1.9.0） ----------------
// 仍是"视线与云层平面求交、每像素采一次噪声"的平面云：没有步进、不抖动、
// 镜头怎么动都不闪。但把"怎么长"和"怎么亮"都重做了：
//
//   1) 形状：频带拆细（低/中/高 0.30/0.45/0.25）× 三个八度 + 域扭曲 + 边缘侵蚀，
//      大团、碎边、缝隙都在，不再是几个软疙瘩铺满天空；
//   2) 受光：把密度当"厚度"，用密度场的坡度算出伪法线，再跟太阳方向点乘。
//      这是"蓬松"的关键 —— 顶面积光、背光坡面转暗、云底偏灰蓝，
//      以前只有一个常数亮度 + 一点环采阴影，看着就是棉花糖；
//   3) 卷云：上面再挂一层又薄又长的丝状高云（横向拉长、半透明），
//      给天空一点"轻浮"的层次，不是一律积云。

// 积云层：返回"云色 × 覆盖率"与透过率，供 final 做 color*T + col 的合成
vec3 ssCumulus(vec3 worldDir, vec3 camPos, vec3 sunDir, float t,
               vec3 sunColor, vec3 ambientColor, out float trans) {
    trans = 1.0;
    const float CL_ALT = 190.0;
    float dz = CL_ALT - camPos.y;
    float tHit = dz / max(worldDir.y, 1.0e-4);
    if (worldDir.y < 1.0e-3 || tHit > 1100.0) return vec3(0.0);

    float nearFade = smoothstep(0.0, 3.0, tHit);
    float farFade  = 1.0 - smoothstep(700.0, 1100.0, tHit);

    vec2 hit = worldDir.xz * tHit;
    hit += vec2(mod(camPos.x, 256.0), mod(camPos.z, 256.0));
    hit += vec2(t * 0.0035, t * 0.0016);

    vec2 q = hit * 0.040;

#if CLOUDS == 2
    float amount  = 0.06;
    float opacity = 0.26;
#else
    float amount  = 0.02;
    float opacity = 0.22;
#endif

    // 远处淡掉高频细节，避免细碎边缘在远处抖动
    float fine = 1.0 - smoothstep(420.0, 900.0, tHit);

    // 域扭曲：把对称的圆疙瘩揉歪
    vec2 warp = vec2(ssNoise2(q * 0.9 + 3.0), ssNoise2(q * 0.9 + 11.0)) - 0.5;
    vec2 qw = q + warp * 0.28;

    // 主密度场
    float shape = ssCloudShape(qw, fine);
    float dens = shape * smoothstep(0.0, 0.4 - opacity, shape - 0.55 + amount);
    dens = clamp(dens * 1.8, 0.0, 1.0);

    // 边缘侵蚀：再叠一层高频噪声，把团块边缘揉碎
    float erode = ssNoise2(qw * 3.1 + 41.0);
    dens = max(dens - (1.0 - erode) * 0.05 * fine, 0.0);

    dens *= nearFade * farFade;
    if (dens < 0.004) return vec3(0.0);

    // ---- 受光：伪高度场法线 ----
    // 只对"确实是云"的像素算，天空像素早已在上面 return 掉了，省一大截。
    // 坡度用一档频带估（比整套 shape 便宜三分之二），够用。
    const float E = 0.06;                 // q 单位
    float wstep = E / 0.040;              // 对应的世界格数
    float hA = ssCloudBand(qw, fine);
    float hX = ssCloudBand(qw + vec2(E, 0.0), fine);
    float hZ = ssCloudBand(qw + vec2(0.0, E), fine);
    // 厚度起伏 55 格：太小像贴纸，太大像尖刺
    vec3 nP = normalize(vec3(-(hX - hA) * 55.0 / wstep, 1.0, -(hZ - hA) * 55.0 / wstep));

    // 太阳方向抬一点（云的顶面本来就朝上受光），否则低太阳时整片发黑
    vec3 sunP = normalize(vec3(sunDir.x, max(sunDir.y, 0.0) * 0.55 + 0.45, sunDir.z));
    float ndl = max(dot(nP, sunP), 0.0);

    float shade = 0.22 + 1.05 * ndl;      // 顶面 1.27、背光面 0.22
    vec3 cloudCol = ambientColor * (0.58 + 0.30 * shade) + sunColor * (shade * 0.95);

    // 银边：视线正对太阳、又处在云体薄边时的前向散射
    float vdotl = max(dot(worldDir, sunDir), 0.0);
    cloudCol += sunColor * pow(vdotl, 12.0) * pow(1.0 - dens, 4.0) * 0.55;

    float T = exp(-dens * 1.6);
    trans = T;
    return cloudCol * (1.0 - T);
}

// 卷云层：更高、更薄、拉成丝
vec3 ssCirrus(vec3 worldDir, vec3 camPos, float t,
              vec3 sunColor, vec3 ambientColor, out float trans) {
    trans = 1.0;
    const float CI_ALT = 252.0;
    float dz = CI_ALT - camPos.y;
    float tHit = dz / max(worldDir.y, 1.0e-4);
    if (worldDir.y < 1.0e-3 || tHit > 1400.0) return vec3(0.0);

    float farFade = 1.0 - smoothstep(900.0, 1400.0, tHit);

    vec2 hit = worldDir.xz * tHit;
    hit += vec2(mod(camPos.x, 256.0), mod(camPos.z, 256.0));
    // 卷云飘得比积云快，方向也略微不同
    hit += vec2(t * 0.012, t * 0.004);

    // 横向拉长、纵向压扁 → 丝状（不是一团一团的）
    vec2 cq = vec2(hit.x * 0.010, hit.y * 0.038);
    float n = ssNoise2(cq) * 0.55 + ssNoise2(cq * 2.3 + 5.7) * 0.30
            + ssNoise2(cq * 4.9 + 11.3) * 0.15;
    // 越贴近地平线视线越"侧看"这层云，丝会被拉成一整条亮带 —— 按仰角淡掉
    float upFade = smoothstep(0.04, 0.22, worldDir.y);
    float a = clamp((n - 0.64) * 4.5, 0.0, 1.0) * farFade * upFade * 0.40;

    if (a < 0.004) return vec3(0.0);

    vec3 col = ambientColor * 0.55 + sunColor * 0.62;
    trans = 1.0 - a;
    return col * a;
}

// 两层合成：卷云在远处（先算），积云在近处（后盖上去）
vec3 ssCloudFlat(vec3 worldDir, vec3 camPos, vec3 sunDir, float t,
                 vec3 sunColor, vec3 ambientColor, out float transmittance) {
    float tCum, tCir;
    vec3 cir = ssCirrus(worldDir, camPos, t, sunColor, ambientColor, tCir);
    vec3 cum = ssCumulus(worldDir, camPos, sunDir, t, sunColor, ambientColor, tCum);
    // 最终 final 会做 color*T + col：两层叠加要合成成一组 T / col
    transmittance = tCir * tCum;
    return cir * tCum + cum;
}

// ---------------- 正圆日月 ----------------
//
// 【v1.8.0】原来的 ssCelestialDisc / ssSkyPixel / ssHorizonFactor 整块删掉了。
// 那套"擦除圈"的前提是原版方块日月会出现在 colortex0 的天空里 —— 现在这个前提
// 已经不成立：gbuffers_skytextured 在源头就把日月四边形 discard 了。
// 圆盘现在由 include/ss_celsky.glsl 里的 ssCelestialBody 直接叠加绘制。


#endif
