using System;
using System.Collections.Generic;
using System.IO;
using System.Text.Json;
using System.Text.Json.Nodes;
using AsmResolver.DotNet;
using BsVm.Format;
using BsVm.Runtime;

namespace BsVm.Rewriter
{
    /// Runs the two passes (spec 8.2), copies the runtime and the host files, verifies the output (step 8),
    /// and writes vm-report.json (step 9). On any failure the files written by this run are removed.
    internal static class Builder
    {
        public static void Build(string input, string outDir, string stem, string target,
            List<MethodEntry> inEntries, int[] selected, List<ReportRow> rows, string hashIn)
        {
            string inputDir = Path.GetDirectoryName(input);
            string runtimeSrc = typeof(Vm).Assembly.Location;
            string runtimeDst = Path.Combine(outDir, VmFormat.RuntimeAssemblyName + ".dll");
            string rcSrc = Path.Combine(inputDir, stem + ".runtimeconfig.json");
            string rcDst = Path.Combine(outDir, stem + ".runtimeconfig.json");
            string depsSrc = Path.Combine(inputDir, stem + ".deps.json");
            string depsDst = Path.Combine(outDir, stem + ".deps.json");
            string reportPath = Path.Combine(outDir, "vm-report.json");
            string pass1 = Path.Combine(outDir, "_bsvm_pass1_" + Guid.NewGuid().ToString("N") + ".tmp");

            List<string> written = new List<string>();
            try
            {
                // Pass 1: placeholder tokens in the blobs. The holder's ldtoken tokens are read back from this output.
                Emit.WritePass(input, pass1, selected, null);
                uint[] tokens = Verify.HolderTokens(Verify.FindHolder(ModuleDefinition.FromFile(pass1)));

                // Pass 2: the real tokens. Blob sizes do not depend on token values, so the metadata layout is the same.
                written.Add(target);
                Emit.WritePass(input, target, selected, tokens);

                written.Add(runtimeDst);
                File.Copy(runtimeSrc, runtimeDst, false);
                written.Add(rcDst);
                File.Copy(rcSrc, rcDst, false);
                if (File.Exists(depsSrc))
                {
                    written.Add(depsDst);
                    DepsEdit.Apply(depsSrc, depsDst, runtimeSrc);
                }

                Verify.Check(input, target, inEntries, selected, tokens, hashIn, selected.Length);

                written.Add(reportPath);
                Report.Write(reportPath, rows);
            }
            catch (Exception)
            {
                foreach (string f in written) TryDelete(f);
                throw;
            }
            finally
            {
                TryDelete(pass1);
            }
        }

        private static void TryDelete(string path)
        {
            try
            {
                if (File.Exists(path)) File.Delete(path);
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
    }

    /// Adds BsVm.Runtime to the host's deps.json, so that the default host can load it from the output folder.
    internal static class DepsEdit
    {
        public static void Apply(string src, string dst, string runtimePath)
        {
            Version v = System.Reflection.AssemblyName.GetAssemblyName(runtimePath).Version;
            string ver = v.Major + "." + v.Minor + "." + Math.Max(v.Build, 0);
            string rtName = VmFormat.RuntimeAssemblyName;
            string libKey = rtName + "/" + ver;

            JsonObject root = JsonNode.Parse(File.ReadAllText(src)).AsObject();
            string appPrefix = RootAppPrefix(root);

            JsonObject targets = root["targets"].AsObject();
            List<JsonObject> targetObjects = new List<JsonObject>();
            foreach (KeyValuePair<string, JsonNode> kv in targets) targetObjects.Add(kv.Value.AsObject());

            int patched = 0;
            foreach (JsonObject t in targetObjects)
            {
                string rootKey = null;
                foreach (KeyValuePair<string, JsonNode> kv in t)
                {
                    if (kv.Key.StartsWith(appPrefix, StringComparison.Ordinal)) rootKey = kv.Key;
                }
                if (rootKey == null) continue;

                JsonObject rootEntry = t[rootKey].AsObject();
                if (rootEntry["dependencies"] == null) rootEntry["dependencies"] = new JsonObject();
                rootEntry["dependencies"].AsObject()[rtName] = ver;

                t[libKey] = new JsonObject
                {
                    ["runtime"] = new JsonObject { [rtName + ".dll"] = new JsonObject() },
                };
                patched++;
            }
            if (patched == 0) throw new InvalidOperationException("deps.json has no target for the application");

            JsonObject libraries = root["libraries"].AsObject();
            libraries[libKey] = new JsonObject
            {
                ["type"] = "project",
                ["serviceable"] = false,
                ["sha512"] = string.Empty,
            };

            File.WriteAllText(dst, root.ToJsonString(new JsonSerializerOptions { WriteIndented = true }));
        }

        /// The key prefix of the application's own library entry, e.g. "Fixture/".
        private static string RootAppPrefix(JsonObject root)
        {
            JsonObject libs = root["libraries"].AsObject();
            foreach (KeyValuePair<string, JsonNode> kv in libs)
            {
                JsonNode t = kv.Value == null ? null : kv.Value["type"];
                if (t != null && t.ToString() == "project") return kv.Key.Substring(0, kv.Key.IndexOf('/') + 1);
            }
            throw new InvalidOperationException("deps.json has no project library entry");
        }
    }
}
