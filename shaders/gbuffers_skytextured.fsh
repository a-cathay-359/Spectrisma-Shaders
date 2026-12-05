#version 330 compatibility

// ============================================================
// gbuffers_skytextured —— 日月四边形源头丢弃（v1.8.0，学 Complementary）
//
// 原版太阳/月亮走的不是 skybasic，而是 "skytextured" 这个程序：它把
// sun.png / moon_phases.png 两张四边形当成"带贴图的天穹元素"画出来。
// 我们的包以前没有这个程序，于是那两张白方片被原封不动画进 colortex0，
// 才需要事后用擦除圈去盖 —— 先弄脏再擦，日落时投影一大就露馅。
//
// 现在在这里直接把日月四边形 discard：像素连一个都不产生，天空里干净了，
// 圆盘由 include/ss_celsky.glsl 的解析函数自己画，一个擦除都不用做。
// 其余自定义天穹贴图（服务器自建天空、末地/下界天空）原样透过，
// 不把这个包的用户看到的天空顶掉。
// ============================================================

uniform sampler2D gtexture;
uniform int renderStage;
uniform vec3 sunPosition;
uniform mat4 gbufferProjectionInverse;
uniform float viewWidth;
uniform float viewHeight;

in vec2 texcoord;
flat in vec4 vcolor;

void main() {
    vec2 tSize = vec2(textureSize(gtexture, 0));

    // 当前像素的视线方向（视线空间），用来判断是"太阳侧"还是"月亮侧"
    vec4 ndcPos = vec4((gl_FragCoord.xy / vec2(viewWidth, viewHeight)) * 2.0 - 1.0, 1.0, 1.0);
    vec4 vPos4 = gbufferProjectionInverse * ndcPos;
    vec3 nView = normalize(vPos4.xyz / vPos4.w);
    float VdotS = dot(nView, normalize(sunPosition));

    bool isSun = false;
    bool isMoon = false;

#ifdef IS_IRIS
    // Iris 提供的官方渲染阶段：最可靠
    isSun  = (renderStage == MC_RENDER_STAGE_SUN);
    isMoon = (renderStage == MC_RENDER_STAGE_MOON);
    #if IRIS_VERSION < 10814
        // 旧 Iris 版本会把太阳错报成 MOON，按太阳侧兜底（同 Complementary）
        if (VdotS > 0.0) isSun = true;
    #endif
#else
    // 拿不到 renderStage 时退回贴图尺寸 + 太阳侧判定。
    // 我们的 sun.png 是 32×32、moon_phases.png 是 128×64，尺寸独一无二。
    bool sizeMatch = (abs(tSize.x - 32.0) < 0.5 && abs(tSize.y - 32.0) < 0.5)
                  || (abs(tSize.x - 128.0) < 0.5 && abs(tSize.y - 64.0) < 0.5);
    isSun  = sizeMatch && VdotS > 0.0;
    isMoon = sizeMatch && VdotS <= 0.0;
#endif

    // 日月四边形：整片丢弃，像素退回天空渐变，圆盘由 final.fsh 解析绘制
    if (isSun || isMoon) discard;

    // 自定义天穹：原样输出（含 alpha），交给 Iris 的混合
    gl_FragColor = texture2D(gtexture, texcoord) * vcolor;
}
