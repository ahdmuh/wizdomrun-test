using System.IO;
using System.Linq;
using UnityEditor;
using UnityEditor.Build.Reporting;
using UnityEngine;

// Builds the macOS client experiment build: a release player with FrameTimeLogger compiled in and frame timing
// stats on. Project settings are restored afterwards, so normal builds are unchanged.
//   Menu: WizdomRun > Build macOS Perf Test
//   CLI:  Unity -batchmode -quit -projectPath <unity> -executeMethod PerfBuild.BuildMacOS
public static class PerfBuild
{
    private const string DEFINE = "WIZDOM_PERF_LOG";
    private const string OUTPUT = "../../../../perf-build/WizdomRun-perf.app";

    [MenuItem("WizdomRun/Build macOS Perf Test")]
    public static void BuildMacOS()
    {
        string[] scenes = EditorBuildSettings.scenes.Where(scene => scene.enabled).Select(scene => scene.path).ToArray();
        Debug.Assert(scenes.Length > 0, "no scenes enabled in Build Settings");
        string output = Path.GetFullPath(Path.Combine(Application.dataPath, OUTPUT));
        Directory.CreateDirectory(Path.GetDirectoryName(output));

        bool frameTimingBefore = PlayerSettings.enableFrameTimingStats;
        PlayerSettings.enableFrameTimingStats = true;
        try
        {
            BuildPlayerOptions options = new BuildPlayerOptions
            {
                scenes = scenes,
                locationPathName = output,
                target = BuildTarget.StandaloneOSX,
                options = BuildOptions.None,
                extraScriptingDefines = new[] { DEFINE },
            };
            BuildReport report = BuildPipeline.BuildPlayer(options);
            Debug.Assert(report != null, "BuildPlayer returned no report");
            Debug.Log($"PerfBuild: {report.summary.result}, {report.summary.totalErrors} errors, output {output}");
            if (report.summary.result != BuildResult.Succeeded && Application.isBatchMode)
            {
                EditorApplication.Exit(1);
            }
        }
        finally
        {
            PlayerSettings.enableFrameTimingStats = frameTimingBefore;
        }
    }
}
