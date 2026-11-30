#!/usr/bin/env python3
"""Turn every finding that was NOT patched into one entry in URA's risk-acceptance format (pilot brief v2, §4).

Inputs:  grype JSON for the runtime image, the list of packages whose libraries the solver actually loads
         (from ldd over every binary/library in the image), and the open SonarQube issues (API JSON).
Output:  risk/entries.json (one entry per finding) + risk/summary.md.
Nothing here accepts a risk: `status` stays empty and every proposed value is labelled for URA to confirm.
"""
import json, hashlib, sys, datetime, collections, pathlib
grype_json, loaded_txt, sonar_json, image_name, out = sys.argv[1:6]
out = pathlib.Path(out); out.mkdir(parents=True, exist_ok=True)
loaded = set(open(loaded_txt).read().split())
now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z"
APP = {"applicationPublicId": "TBC-URA (Nexus IQ application id)", "applicationName": "windDrivenRainFoam (v2606 translation)",
       "organizationName": "TBC-URA"}
RUNTIME = ("Runs as an unprivileged user inside a read-only Apptainer image; only the case directory is writable. "
           "Batch job with no network listener, no shell or web input; its only input is the operator-supplied case files. "
           "No compiler, binutils, curl, ssh or mpirun in the image (removed in remediation).")
def sev_impact(s): return {"Critical": "High", "High": "High", "Medium": "Moderate"}.get(s, "Low")
def cvss(v):
    sc = [c["metrics"]["baseScore"] for c in v.get("cvss", []) if c.get("metrics", {}).get("baseScore") is not None]
    for r in [] if sc else v.get("relatedVulnerabilities", []):
        sc += [c["metrics"]["baseScore"] for c in r.get("cvss", []) if c.get("metrics", {}).get("baseScore") is not None]
    return max(sc) if sc else None
entries, rows = [], []
for m in json.load(open(grype_json))["matches"]:
    v, a = m["vulnerability"], m["artifact"]
    score, pkg = cvss(v), a["name"]
    used = pkg in loaded
    fix = v.get("fix", {}); fstate = fix.get("state")
    why_unpatched = {"not-fixed": "Ubuntu has not published a fixed package for noble (state: not-fixed).",
                     "wont-fix": "Ubuntu has decided not to fix this in noble (state: wont-fix).",
                     "fixed": f"Fix {', '.join(fix.get('versions', []))} is newer than the pinned snapshot; next snapshot bump picks it up."}.get(fstate, f"fix state: {fstate}")
    reach = (f"{pkg} is loaded by the solver or OpenFOAM at run time (ldd evidence), so the code is present in the process; "
             "exposure is limited to the local case files the operator supplies.") if used else (
             f"{pkg} is part of the Ubuntu base system and is not loaded by any solver, OpenFOAM or MPI binary or library "
             "in the image (ldd over every executable and .so; hpc/security/scans/runtime-loaded-packages.txt). The solver never executes it.")
    residual = ("Low" if (not used or v["severity"] in ("Low", "Negligible", "Medium")) else "Moderate")
    e = {"policyViolationId": "PREVIEW-" + hashlib.sha1(f"{v['id']}|{pkg}|{a['version']}".encode()).hexdigest()[:12],
         **APP, "componentDisplayName": f"{pkg} {a['version']}",
         "policyName": f"Security-{v['severity']} (preview: Grype stand-in for Nexus IQ)",
         "threatLevel": round(score) if score is not None else None, "cveRefId": v["id"], "cveScore": score,
         "environment": "TBC-URA", "impact": sev_impact(v["severity"]), "isFalsePositive": False,
         "residualRisk": residual + " (proposed)",
         "riskAcceptance": f"Proposed for URA decision. {why_unpatched} {reach}",
         "mitigation": RUNTIME + (" Package not on the solver's execution path." if not used else ""),
         "status": "", "savedAt": now,
         "risksAndRecommendations": f"{v['id']} ({v['severity']}) in {pkg} {a['version']}: {(v.get('description') or '').strip()[:300]} "
                                     f"Recommendation: rebuild on the next Ubuntu snapshot that ships a fix and rescan; "
                                     f"{'confirm with URA whether the code path is reachable from case input' if used else 'no action needed beyond the rebuild'}."}
    entries.append(e); rows.append((v["severity"], fstate, used, pkg))
for i in json.load(open(sonar_json))["issues"]:
    rule = i["rule"].split(":")[-1]
    e = {"policyViolationId": "PREVIEW-SQ-" + i["key"][:12], **APP,
         "componentDisplayName": f"{i['component'].split(':')[-1]}:{i.get('line')} (calls OpenFOAM v2606)",
         "policyName": f"SonarQube {i['severity']} {i['type']} ({rule})", "threatLevel": None, "cveRefId": None, "cveScore": None,
         "environment": "TBC-URA", "impact": "Low", "isFalsePositive": False, "residualRisk": "Low (proposed)",
         "riskAcceptance": "Proposed for URA decision. The reported path ends inside upstream OpenFOAM v2606 library code, not the solver. "
                           "Patching it means forking OpenFOAM, which is outside the translation scope and would change the target stack.",
         "mitigation": RUNTIME + " The selected scheme is fixed by the case's fvSchemes and validated at start-up by OpenFOAM's "
                       "run-time selection, which aborts with FOAM FATAL on an unknown name; the batch job fails on FOAM FATAL. "
                       "The reference case ran to End on every run.",
         "status": "", "savedAt": now,
         "risksAndRecommendations": f"Static-analysis path warning '{i['message'][:200]}'. Recommendation: report upstream to OpenCFD; "
                                     "re-check when the OpenFOAM version is next bumped."}
    entries.append(e); rows.append(("SonarQube", "n/a", True, e["componentDisplayName"]))
json.dump(entries, open(out / "entries.json", "w"), indent=2)
c = collections.Counter((r[0], r[1], "loaded" if r[2] else "not loaded") for r in rows)
with open(out / "summary.md", "w") as f:
    f.write(f"# Risk-acceptance entries for {image_name}\n\n{len(entries)} entries (one per unpatched finding).\n\n| severity | fix state | loaded by solver | count |\n|---|---|---|---|\n")
    for k, n in sorted(c.items(), key=lambda x: -x[1]): f.write(f"| {k[0]} | {k[1]} | {k[2]} | {n} |\n")
print(len(entries)); print(open(out / "summary.md").read())
