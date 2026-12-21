using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Text.Json;

namespace BsVm.Rewriter
{
    /// vm-report.json (spec section 4). Written to a temporary file first, then moved into place.
    internal static class Report
    {
        public static void Write(string path, List<ReportRow> rows)
        {
            int rewritten = 0, eligible = 0, excluded = 0;
            foreach (ReportRow r in rows)
            {
                if (r.Status == "rewritten") rewritten++;
                else if (r.Status == "eligible") eligible++;
                else if (r.Status == "excluded") excluded++;
                else throw new InvalidOperationException("bad report status " + r.Status);
            }
            if (rewritten + eligible + excluded != rows.Count) throw new InvalidOperationException("report counts do not add up");

            string tmp = path + ".tmp";
            using (FileStream fs = File.Create(tmp))
            {
                using (Utf8JsonWriter w = new Utf8JsonWriter(fs, new JsonWriterOptions { Indented = true }))
                {
                    w.WriteStartObject();
                    w.WriteStartArray("methods");
                    foreach (ReportRow r in rows)
                    {
                        w.WriteStartObject();
                        w.WriteString("type", r.Type);
                        w.WriteString("method", r.Method);
                        w.WriteString("status", r.Status);
                        if (r.Reason == null) w.WriteNull("reason");
                        else w.WriteString("reason", r.Reason);
                        w.WriteEndObject();
                    }
                    w.WriteEndArray();
                    w.WriteStartObject("summary");
                    w.WriteNumber("selected", rows.Count);
                    w.WriteNumber("rewritten", rewritten);
                    w.WriteNumber("eligible", eligible);
                    w.WriteNumber("excluded", excluded);
                    w.WriteEndObject();
                    w.WriteEndObject();
                }
            }
            File.Move(tmp, path, true);
        }
    }
}
