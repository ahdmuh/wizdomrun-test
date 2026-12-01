#if WIZDOM_PERF_LOG
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using UnityEngine;
using UnityEngine.SceneManagement;

// Test-build only frame time logger for the client experiment; compiled out unless WIZDOM_PERF_LOG is defined.
// Keeps every frame in memory and writes CSV only on scene change, pause and quit, so disk I/O never lands
// inside a measured frame. GPU frame time needs Player Settings > Frame Timing Stats enabled; -1 when unavailable.
public class FrameTimeLogger : MonoBehaviour
{
    private const int INITIAL_CAPACITY = 1 << 16;
    private const string HEADER = "t_s,scene,frame_ms,cpu_frame_ms,gpu_frame_ms,mono_used_mb,allocated_mb";

    private struct Sample
    {
        public float timeSeconds;
        public int sceneIndex;
        public float frameMs;
        public float cpuFrameMs;
        public float gpuFrameMs;
        public float monoUsedMb;
        public float allocatedMb;
    }

    private readonly List<Sample> samples = new List<Sample>(INITIAL_CAPACITY);
    private readonly List<string> sceneNames = new List<string>();
    private readonly FrameTiming[] timings = new FrameTiming[1];
    private int currentScene = -1;
    private string outputPath;

    // Create one logger that survives scene loads, before the first scene starts
    [RuntimeInitializeOnLoadMethod(RuntimeInitializeLoadType.BeforeSceneLoad)]
    private static void Install()
    {
        GameObject host = new GameObject("FrameTimeLogger");
        DontDestroyOnLoad(host);
        host.AddComponent<FrameTimeLogger>();
        Debug.Assert(host.GetComponent<FrameTimeLogger>() != null, "FrameTimeLogger was not added");
    }

    // Name the output file after the device and start time, and track scene changes
    private void Awake()
    {
        string stamp = System.DateTime.UtcNow.ToString("yyyyMMdd'T'HHmmss'Z'", CultureInfo.InvariantCulture);
        string platform = Application.platform.ToString().ToLowerInvariant();
        outputPath = Path.Combine(Application.persistentDataPath, $"frametime_{platform}_{stamp}.csv");
        File.WriteAllText(outputPath, HEADER + "\n");
        Debug.Assert(File.Exists(outputPath), "frame time log could not be created");
        SceneManager.activeSceneChanged += OnActiveSceneChanged;
        Debug.Log($"FrameTimeLogger writing to {outputPath}");
    }

    // Record one sample per frame
    private void Update()
    {
        FrameTimingManager.CaptureFrameTimings();
        uint captured = FrameTimingManager.GetLatestTimings(1, timings);
        Sample sample = new Sample
        {
            timeSeconds = Time.realtimeSinceStartup,
            sceneIndex = currentScene,
            frameMs = Time.unscaledDeltaTime * 1000f,
            cpuFrameMs = captured > 0 ? (float)timings[0].cpuFrameTime : -1f,
            gpuFrameMs = captured > 0 ? (float)timings[0].gpuFrameTime : -1f,
            monoUsedMb = UnityEngine.Profiling.Profiler.GetMonoUsedSizeLong() / 1048576f,
            allocatedMb = UnityEngine.Profiling.Profiler.GetTotalAllocatedMemoryLong() / 1048576f,
        };
        Debug.Assert(sample.frameMs >= 0f, "negative frame time");
        samples.Add(sample);
    }

    // Flush the previous scene's frames, then label new frames with the new scene
    private void OnActiveSceneChanged(Scene previous, Scene next)
    {
        Flush();
        sceneNames.Add(next.name);
        currentScene = sceneNames.Count - 1;
        Debug.Assert(currentScene >= 0, "scene index not set");
    }

    // iOS may kill a backgrounded app without calling quit, so flush on pause too
    private void OnApplicationPause(bool paused)
    {
        if (paused) { Flush(); }
    }

    private void OnApplicationQuit()
    {
        Flush();
    }

    // Append buffered samples to the CSV and clear the buffer
    private void Flush()
    {
        if (samples.Count == 0 || outputPath == null) { return; }
        StringBuilder builder = new StringBuilder(samples.Count * 64);
        foreach (Sample sample in samples)
        {
            string scene = sample.sceneIndex >= 0 ? sceneNames[sample.sceneIndex] : "boot";
            builder.Append(sample.timeSeconds.ToString("F4", CultureInfo.InvariantCulture)).Append(',')
                .Append(scene).Append(',')
                .Append(sample.frameMs.ToString("F3", CultureInfo.InvariantCulture)).Append(',')
                .Append(sample.cpuFrameMs.ToString("F3", CultureInfo.InvariantCulture)).Append(',')
                .Append(sample.gpuFrameMs.ToString("F3", CultureInfo.InvariantCulture)).Append(',')
                .Append(sample.monoUsedMb.ToString("F2", CultureInfo.InvariantCulture)).Append(',')
                .Append(sample.allocatedMb.ToString("F2", CultureInfo.InvariantCulture)).Append('\n');
        }
        File.AppendAllText(outputPath, builder.ToString());
        samples.Clear();
        Debug.Assert(samples.Count == 0, "buffer not cleared");
    }
}
#endif
