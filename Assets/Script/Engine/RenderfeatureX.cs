using System.Collections;
using System.Collections.Generic;
using UnityEngine;
using UnityEngine.Rendering;
using UnityEngine.Rendering.Universal;
using RendererFeatureSettings;

public class RenderfeatureX : ScriptableRendererFeature
{
    private static RenderfeatureX _instance;

    public static RenderfeatureX Instance => _instance;
    
    private UnderWaterPostPass _underWaterPostPass;

    public override void Create()
    {
        _underWaterPostPass = new UnderWaterPostPass(RenderPassEvent.BeforeRenderingPostProcessing);
        
        _instance = this;
    }

    public override void AddRenderPasses(ScriptableRenderer renderer, ref RenderingData renderingData)
    {
        CameraData cameraData = renderingData.cameraData;

        bool GameCamera = cameraData.cameraType == CameraType.Game;
        bool SceneViewCam = cameraData.cameraType == CameraType.SceneView;

        if (GameCamera || SceneViewCam)
        {
            var stack = VolumeManager.instance.stack;
            
            GetCameraPosArg(cameraData.camera);
            
            //WaterPost
            var underWaterVolume = stack.GetComponent<UnderWaterVolume>();
            if (underWaterVolume != null && underWaterVolume.IsActive())
            {
                _underWaterPostPass.SetVolume(underWaterVolume);
                renderer.EnqueuePass(_underWaterPostPass);
            }
        }
    }
    
    private Vector3 centerPos;
    private Vector2 viewRectSize;
    void GetCameraPosArg(Camera camera)
    {
        // if(!CameraChange(camera))
        //     return;

        // 视椎体与 y=0 水平面的 XZ AABB: b = (minX, minZ, maxX, maxZ)
        Vector4 b = RenderHelper.GetFrustumPlaneXZBounds(camera, 0f);

        centerPos.Set((b.x + b.z) * 0.5f, 0f, (b.y + b.w) * 0.5f);
        viewRectSize.Set((b.z - b.x) * 0.5f, (b.w - b.y) * 0.5f);
    }
}
