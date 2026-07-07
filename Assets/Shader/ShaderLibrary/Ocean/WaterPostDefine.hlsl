#ifndef WATER_POST_DEFINE_INCLUDED
#define WATER_POST_DEFINE_INCLUDED

// ============================================================
// 水面 Y 位置编解码常量 (WaterMask Pass ↔ 水下后处理 共享契约)
//
//   编码 (顶点):
//     Ocean_Array.shader WaterMask Pass 把水面顶点世界 Y 写入 mask 图 R 通道
//     yPercent = (clamp(y, MIN, MAX) + OFFSET) / RANGE + HALF_MIN
//
//   解码 (后处理):
//     WaterPost.shader 从 mask 图 R 通道反解回世界 Y
//     y = yPercent * RANGE - OFFSET
//
//   ⚠️  水面 Y 允许范围调整时, 只需要在这里改这 4 个常量, 编/解一致性由宏保证
// ============================================================
#define WATER_Y_MIN     (-100.0)     // 水面 Y 允许下界 (米)
#define WATER_Y_MAX     ( 100.0)     // 水面 Y 允许上界 (米)
#define WATER_Y_RANGE   (200.0)     // MAX - MIN
#define WATER_Y_OFFSET  ( 100.0)     // -MIN, 把 [-MIN, MAX] 平移到 [0, RANGE]

// —— 编码宏 (WaterMask Pass frag 用) ——
// clamp 防止越界; +HALF_MIN 避免与"空像素/未渲染"的 0 值冲突, 下游用 step/mask 时不会误判
// 依赖: HALF_MIN 由 Core.hlsl (CommonMath.hlsl) 提供; 调用点必须先 include Core.hlsl
#define WATER_Y_ENCODE(y) ((clamp((y), WATER_Y_MIN, WATER_Y_MAX) + WATER_Y_OFFSET) / WATER_Y_RANGE + HALF_MIN)

// —— 解码宏 (WaterPost.shader frag 用) ——
// 直接反解, 不做 clamp (mask 图理论上永远在 [0, 1] 范围内)
#define WATER_Y_DECODE(p) ((p) * WATER_Y_RANGE - WATER_Y_OFFSET)

#endif // WATER_POST_DEFINE_INCLUDED
