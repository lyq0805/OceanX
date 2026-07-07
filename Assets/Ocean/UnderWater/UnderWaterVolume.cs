using UnityEngine;
using UnityEngine.Rendering;

// _WaterMask_G 俯视 RT 分辨率档位 (固定 2 的幂, 避免美术误设非对齐尺寸)
//   显存占用 (R16_UNorm): _256=128KB / _512=512KB / _1024=2MB / _2048=8MB / _4096=32MB
public enum WaterMaskResolution
{
    _256  = 256,
    _512  = 512,
    _1024 = 1024,
    _2048 = 2048,
    _4096 = 4096,
}

// VolumeParameter<T> 的封装类: Volume 系统要求每个泛型参数有具体子类才能在 Inspector 中正确序列化和显示
[System.Serializable]
public sealed class WaterMaskResolutionParameter : VolumeParameter<WaterMaskResolution>
{
    public WaterMaskResolutionParameter(WaterMaskResolution value, bool overrideState = false)
        : base(value, overrideState) { }
}

// 吃水线 / 水下效果 Volume
// —— 系统级 ——
//   Enable        : 总开关 - 整个 UnderWaterPostPass 是否运行 (含俯视 RT 捕获 + 后处理)
//   Padding       : 俯视 RT 覆盖范围 (基于近平面 4 角 XZ) 向外扩展的距离 (米)
//                   必须 ≥ 主相机视见水面 Mesh 的最远横向距离, 否则边缘水面会漏拍 (RT 出现黑边/全黑)
//   MaskResolution: 俯视 RT 分辨率档位 - 越高水面采样越精细但显存↑, 移动端建议 _1024, PC 默认 _2048
// —— 水下染色 + 水线 (打包为 _UW_UnderParam) ——
//   UnderTint            : 水下叠色 (与原图相乘); 由 shader 内 lerp(1, tint, t*strength) 决定; 同时复用为雾色
//   UnderStrength        : 水下叠色强度 0..1
//   WaterThickness       : 水线高光带 "实心" 部分的半宽 (米)
//   WaterThicknessSmooth : 水线高光带边缘 "羽化" 宽度 (米)
//   WaterThicknessCol    : 水线高光带颜色 (与原图相乘)
// —— 能见度雾 (打包为 _UW_VisibilityParam) ——
//   VisibilityDistance        : 能见度距离 (米) - 雾因子 ~63% 处; 内部转换为 density = 1 / Distance 注入 shader
//   VisibilityStrength        : 能见度强度 0..1 (水上 / 水下都受影响)
//   AboveWaterVisibilityScale : 水上视角看水下物体时, 潜没深度 → 雾距的系数
//                                0=水上不出雾; 1=与水下等强度; 通常 0.3~0.5 更物理
// —— 焦散主图 (打包为 _CausticsParam / _CausticsFlowDepth) ——
//   CausticsTex          : 焦散贴图 (灰度图, R 通道使用); 未指定时 fallback 到 blackTexture
//   CausticsScale        : 焦散贴图缩放 (米/tile); shader 内 uv = worldPos.xz * Scale (Scale = 1/tile_size)
//                          C# 端注入时已乘 0.01, 美术调 1.0 对应 100m/tile, 调 10.0 对应 10m/tile
//   CausticsFlow         : 焦散流动速度 (米/秒, XZ 方向)
//   CausticsPow          : 焦散指数 - pow(c, n) 的 n
//   CausticsStrength     : 焦散强度
//   CausticsStartDepth   : 焦散起始深度 (米) - 0 → Start 米内焦散 0→1 淡入
//   CausticsEndDepth     : 焦散结束深度 (米) - Start → End 米内焦散 1→0 淡出
// —— 焦散扰动 (打包为 _CausticsDistortParam) ——
//   CausticsDistortTex     : 焦散扰动贴图; 未指定时 fallback 到 grayTexture (RG=0.5, 重映射后偏移=0)
//   CausticsDistortScale   : 焦散扰动贴图缩放 (米/tile); C# 端同样乘 0.01
//   CausticsDistortFlow    : 焦散扰动流动速度 (米/秒)
//   CausticsDistortStrength: 焦散扰动强度 (偏移向量乘数)
[System.Serializable, VolumeComponentMenu("Custom/UnderWater")]
public class UnderWaterVolume : VolumeComponent
{
    // ============= 系统级 =============
    [Header("启用 UnderWater 后处理")]
    public BoolParameter                Enable         = new BoolParameter(false, true);

    [Header("俯视 RT 外扩 (米)")]
    public ClampedFloatParameter        Padding        = new ClampedFloatParameter(2f, 0f, 20f, true);

    [Header("俯视 RT 分辨率")]
    public WaterMaskResolutionParameter MaskResolution = new WaterMaskResolutionParameter(WaterMaskResolution._2048, true);

    // ============= 水下染色 + 水线 =============
    // hdr=false, showAlpha=false: 水下色调一般不需要 HDR / Alpha
    [Header("水下染色")]
    public ColorParameter        UnderTint            = new ColorParameter(new Color(0.10f, 0.30f, 0.55f, 1f), false, false, true);

    [Header("水下染色强度")]
    public ClampedFloatParameter UnderStrength        = new ClampedFloatParameter(0.5f, 0f, 1f, true);

    [Header("水线宽度 (米)")]
    public ClampedFloatParameter WaterThickness       = new ClampedFloatParameter(0.1f, 0f, 0.5f, true);

    [Header("水线羽化宽度 (米)")]
    public ClampedFloatParameter WaterThicknessSmooth = new ClampedFloatParameter(0.1f, 0f, 0.5f, true);

    [Header("水线颜色")]
    public ColorParameter        WaterThicknessCol    = new ColorParameter(Color.black);

    // ============= 能见度雾 =============
    [Header("能见度距离 (米)")]
    public ClampedFloatParameter VisibilityDistance   = new ClampedFloatParameter(15f, 0.5f, 200f, true);

    [Header("能见度强度")]
    public ClampedFloatParameter VisibilityStrength   = new ClampedFloatParameter(1f, 0f, 1f, true);

    // 相机在水上看水下物体时, "物体潜没深度 × 此系数" 作为雾距
    //   0    → 水上不出雾, 水下物体清晰可见 (纯观察用)
    //   0.3  → 水上雾比水下弱 (物理: 水面折射/反射削弱吸收累积)
    //   1    → 水上与水下等强度 (雾按潜没深度线性累积)
    //   > 1  → 夸张化, 水上雾比水下还浓 (风格化用)
    [Header("水上能见度系数")]
    public ClampedFloatParameter AboveWaterVisibilityScale = new ClampedFloatParameter(1f, 0f, 5f, true);

    // ============= 焦散主图 =============
    [Header("焦散贴图")]
    public Texture2DParameter    CausticsTex          = new Texture2DParameter(null);

    [Header("焦散贴图缩放 (米/tile)")]
    public FloatParameter        CausticsScale        = new FloatParameter(0.1f, true);

    [Header("焦散流动速度 (米/秒)")]
    public Vector2Parameter      CausticsFlow         = new Vector2Parameter(new Vector2(0.05f, 0.03f));

    [Header("焦散指数 (Pow)")]
    public ClampedFloatParameter CausticsPow          = new ClampedFloatParameter(4f, 1.0f, 16f, true);

    [Header("焦散强度")]
    public ClampedFloatParameter CausticsStrength     = new ClampedFloatParameter(1f, 0f, 5f, true);

    [Header("焦散起始深度 (米)")]
    public ClampedFloatParameter CausticsStartDepth   = new ClampedFloatParameter(1f, 0f, 20f, true);

    [Header("焦散结束深度 (米)")]
    public ClampedFloatParameter CausticsEndDepth     = new ClampedFloatParameter(8f, 0.1f, 20f, true);

    // 相机在水外 (waterThreshold=0) 时焦散整体倍数; 物理上水面会折射/反射光线削弱从水外看到的焦散
    //   1.0 -> 水外也完整显示 (调试方便)
    //   0.5 -> 水外焦散减半
    //   0.0 -> 水外完全看不到焦散 (最物理)
    [Header("焦散水面衰减 (水外乘数)")]
    public ClampedFloatParameter CausticsSurfaceAtten = new ClampedFloatParameter(0.3f, 0f, 1f, true);

    // 焦散颜色 = lerp(白光, UnderTint, ColorMix); 控制焦散偏白光 (清水/泳池) 还是偏水色 (深海/浑水)
    //   0.0 -> 纯白光  (太阳光直接打到水底, 适合泳池)
    //   0.5 -> 白+水色 (典型蓝绿海水)
    //   1.0 -> 纯水色  (深海/浑浊水)
    [Header("焦散颜色关联 (0=白光 / 1=UnderTint)")]
    public ClampedFloatParameter CausticsColorMix     = new ClampedFloatParameter(0.5f, 0f, 1f, true);

    // ============= 焦散扰动 =============
    [Header("焦散扰动贴图")]
    public Texture2DParameter    CausticsDistortTex      = new Texture2DParameter(null);

    [Header("焦散扰动缩放 (米/tile)")]
    public FloatParameter        CausticsDistortScale    = new FloatParameter(0.1f, true);

    [Header("焦散扰动流动速度 (米/秒)")]
    public Vector2Parameter      CausticsDistortFlow     = new Vector2Parameter(new Vector2(0.02f, -0.01f));

    [Header("焦散扰动强度")]
    public ClampedFloatParameter CausticsDistortStrength = new ClampedFloatParameter(0.05f, 0f, 1f, true);

    public bool IsActive() => Enable.value;

    // ============= Shader Property IDs (集中声明, 避免每帧 hash 字符串) =============
    private static readonly int UnderTintID            = Shader.PropertyToID("_UW_UnderTint");
    private static readonly int WaterThicknessColID    = Shader.PropertyToID("_UW_WaterThicknessCol");
    private static readonly int UnderParamID           = Shader.PropertyToID("_UW_UnderParam");       // (UnderStrength, WaterThickness, WaterThicknessSmooth, 0)
    private static readonly int VisibilityParamID      = Shader.PropertyToID("_UW_VisibilityParam");  // (Density=1/Distance, Strength, AboveWaterVisibilityScale, 0)
    private static readonly int CausticsTexID          = Shader.PropertyToID("_CausticsTex");
    private static readonly int CausticsParamID        = Shader.PropertyToID("_CausticsParam");       // (Scale, Pow, Strength, 0)
    private static readonly int CausticsFlowDepthID    = Shader.PropertyToID("_CausticsFlowDepth");   // (FlowX, FlowY, StartDepth, EndDepth)
    private static readonly int CausticsExtraParamID   = Shader.PropertyToID("_CausticsExtraParam");  // (SurfaceAtten, ColorMix, 0, 0)
    private static readonly int CausticsDistortTexID   = Shader.PropertyToID("_CausticsDistortTex");
    private static readonly int CausticsDistortParamID = Shader.PropertyToID("_CausticsDistortParam");// (FlowX, FlowY, Scale, Strength)

    // 复用 Vector4 字段, 避免每帧 GC 分配
    private Vector4 _underParam;
    private Vector4 _visibilityParam;
    private Vector4 _causticsParam;
    private Vector4 _causticsFlowDepth;
    private Vector4 _causticsExtraParam;
    private Vector4 _causticsDistortParam;

    // 由 UnderWaterPostPass 在 Execute 中调用, 把 Volume 参数批量注入到全局 shader 常量
    // PostPass 自身的系统级参数 (_CamXZRect / _WaterMask_G / _UW_FrustumCornersWS) 仍由 PostPass 注入
    public void SetGlobals(CommandBuffer cmd)
    {
        // —— 水下染色 + 水线 (颜色独立, 标量打包) ——
        cmd.SetGlobalVector(UnderTintID,         UnderTint.value.linear);
        cmd.SetGlobalVector(WaterThicknessColID, WaterThicknessCol.value.linear);
        _underParam.Set(UnderStrength.value, WaterThickness.value, WaterThicknessSmooth.value, 0f);
        cmd.SetGlobalVector(UnderParamID, _underParam);

        // —— 能见度雾 (Density = 1 / Distance, 避免 shader 内除法) ——
        float visDensity = 1f / Mathf.Max(VisibilityDistance.value, 0.01f);
        _visibilityParam.Set(visDensity, VisibilityStrength.value, AboveWaterVisibilityScale.value, 0f);
        cmd.SetGlobalVector(VisibilityParamID, _visibilityParam);

        // —— 焦散主图 (未指定 fallback 到 blackTexture 避免引擎默认灰色产生意外亮斑) ——
        Texture cTex = CausticsTex.value != null ? CausticsTex.value : (Texture)Texture2D.blackTexture;
        cmd.SetGlobalTexture(CausticsTexID, cTex);
        _causticsParam.Set(CausticsScale.value * 0.01f, CausticsPow.value, CausticsStrength.value, 0f);
        cmd.SetGlobalVector(CausticsParamID, _causticsParam);
        Vector2 cf = CausticsFlow.value;
        _causticsFlowDepth.Set(cf.x, cf.y, CausticsStartDepth.value, CausticsEndDepth.value);
        cmd.SetGlobalVector(CausticsFlowDepthID, _causticsFlowDepth);
        _causticsExtraParam.Set(CausticsSurfaceAtten.value, CausticsColorMix.value, 0f, 0f);
        cmd.SetGlobalVector(CausticsExtraParamID, _causticsExtraParam);

        // —— 焦散扰动 (未指定 fallback 到 grayTexture, RG=0.5 重映射后偏移=0) ——
        Texture dTex = CausticsDistortTex.value != null ? CausticsDistortTex.value : (Texture)Texture2D.grayTexture;
        cmd.SetGlobalTexture(CausticsDistortTexID, dTex);
        Vector2 df = CausticsDistortFlow.value;
        _causticsDistortParam.Set(df.x, df.y, CausticsDistortScale.value * 0.01f, CausticsDistortStrength.value);
        cmd.SetGlobalVector(CausticsDistortParamID, _causticsDistortParam);
    }
}
