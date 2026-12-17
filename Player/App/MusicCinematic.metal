// 1.23.355 专辑页 / 歌手页背景动画加回：背景最上层的「胶片」效果（SwiftUI .colorEffect，源自 1.23.252）
// 单独一层画在背景最上面（不把下面的模糊图 / Mesh 拉进离屏渲染）：输出预乘 alpha 的颜色叠上去
// - 细胶片颗粒：每秒 12 次换种子（与 SwiftUI 层 12fps 一致，保流畅）
// - 暗角：从中心往四角渐暗
// - 偶尔一道斜向光扫过：周期约 17 秒，扫过约 2.4 秒，其余时间完全没有
#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

static float cine_hash(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

[[ stitchable ]] half4 cinematicFilm(float2 position, half4 color, float2 size, float time,
                                     float grain, float vignette, float sweep) {
    float2 uv = position / max(size, float2(1.0));

    // 暗角：椭圆距离，中心 0、四角约 1
    float2 d = (uv - 0.5) * float2(1.0, 1.15);
    float v = smoothstep(0.35, 0.95, length(d) * 1.35) * vignette;

    // 颗粒：以 2pt 为一格，种子按 12 次/秒跳
    float frame = floor(time * 12.0);
    float n = cine_hash(floor(position * 0.5) + float2(frame * 17.0, frame * 31.0)) - 0.5;
    float g = n * grain;

    // 光扫：period 17 秒，前 2.4 秒从左上扫到右下
    float period = 17.0;
    float ph = fmod(time, period);
    float s = 0.0;
    if (ph < 2.4) {
        float k = ph / 2.4;                              // 0 → 1
        float center = mix(-0.4, 1.6, k);
        float diag = (uv.x + uv.y * 0.6) / 1.6;
        float band = 1.0 - smoothstep(0.0, 0.12, abs(diag - center));
        float env = sin(k * 3.14159);                    // 渐入渐出
        s = band * env * sweep;
    }

    // 合成：先暗角（黑，alpha v），再加颗粒（亮颗粒白 / 暗颗粒黑），再加光扫（白）
    float a = clamp(v + abs(g) + s, 0.0, 1.0);
    if (a <= 0.0001) { return half4(0.0h); }
    float white = (max(g, 0.0) + s);                     // 白色贡献（预乘）
    return half4(half3(half(white)), half(a));
}
