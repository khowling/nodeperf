# Usage: awk -v thread=0 -f extract_kusto.awk vm000000-0.log
# Outputs a JSON array of all JSON objects following lines containing
# "kusto request body:" for the specified thread number (e.g. thread-0).
# Assumptions:
#  - The marker line ends with 'kusto request body:' and the JSON starts on the next
#    non-empty line (first line beginning with { or [).
#  - Each JSON object is balanced in braces { } (or array [ ]) and does not contain
#    unmatched braces inside string literals.
#  - One JSON object per marker.
# If your JSON can contain braces inside strings, we strip quoted strings before
# counting braces to reduce false balance changes.
#
# Post-processing step (END block) normalizes each captured object by:
#  * Re-parsing to extract db and raw multi-line csl value
#  * Removing an opening '(' at the very start and a closing ')' at the very end
#    of the csl (ignoring surrounding whitespace / stray commas)
#  * Collapsing all whitespace (including newlines, tabs, multiple spaces) to single spaces
#  * Emitting a compact valid JSON object: {"db":"..","csl":".."}
 # Outputs a JSON array of all JSON objects following lines containing
 # "kusto request body:" for the specified thread number (e.g. thread-0).
 # Assumptions:
 #  - The marker line ends with 'kusto request body:' and the JSON starts on the next
 #    non-empty line (first line beginning with { or [).
 #  - Each JSON object is balanced in braces { } (or array [ ]) and does not contain
 #    unmatched braces inside string literals.
 #  - One JSON object per marker.
 # If your JSON can contain braces inside strings, we strip quoted strings before
 # counting braces to reduce false balance changes.
 #
 # Post-processing step (END block) normalizes each captured object by:
 #  * Re-parsing to extract db and raw multi-line csl value
 #  * Removing an opening '(' at the very start and a closing ')' at the very end
 #    of the csl (ignoring surrounding whitespace / stray commas)
 #  * Collapsing all whitespace (including newlines, tabs, multiple spaces) to single spaces
 #  * Emitting a compact valid JSON object: {"db":"..","csl":".."}
BEGIN {
  if (thread == "") {
    print "Error: provide thread number via -v thread=NUM (e.g. -v thread=0)" > "/dev/stderr";
    exit 1;
  }
  target_thread = "thread-" thread;
  capturing = 0;
  braceDepth = 0;
  idx = 0;
  outFile = out; # optional -v out=filename
}
  target_thread = "thread-" thread;
  capturing = 0;
  braceDepth = 0;
  idx = 0;
  outFile = out; # optional -v out=filename
 }
# Detect marker line for the chosen thread
$0 ~ target_thread && index($0, "kusto request body:") > 0 {
  capturing = 1;
  braceDepth = 0;
  obj = "";
  next; # move to the next line where JSON should start
}
}
# While capturing, accumulate JSON until braces balance back to zero
capturing {
  # Skip leading blank / non JSON-start lines until we hit { or [
  if (obj == "") {
    if ($0 ~ /^[[:space:]]*$/) next;
    if ($0 !~ /^[[:space:]]*[\[{]/) next;
  }
  line = $0;
  obj = obj (obj=="" ? "" : "\n") line;
  temp = line;
  # Remove double-quoted and single-quoted strings to avoid counting braces inside them
  gsub(/"([^"\\]|\\.)*"/, "", temp);
  gsub(/'([^'\\]|\\.)*'/, "", temp);
  # Count braces (treat arrays similarly by converting [ ])
  # Track both { } and [ ] depths using a single counter approach; arrays can nest in objects.
  openCurlies = gsub(/{/, "&", temp);
  closeCurlies = gsub(/}/, "&", temp);
  openSquares = gsub(/\[/, "&", temp);
  closeSquares = gsub(/\]/, "&", temp);
  braceDepth += (openCurlies + openSquares) - (closeCurlies + closeSquares);
  if (braceDepth == 0) {
    arr[++idx] = obj;
    capturing = 0;
  }
  next;
}
  # Skip leading blank / non JSON-start lines until we hit { or [
  if (obj == "") {
    if ($0 ~ /^[[:space:]]*$/) next;
    if ($0 !~ /^[[:space:]]*[\[{]/) next;
  }
  line = $0;
  obj = obj (obj=="" ? "" : "\n") line;
  temp = line;
  # Remove double-quoted and single-quoted strings to avoid counting braces inside them
  gsub(/"([^"\\]|\\.)*"/, "", temp);
  gsub(/'([^'\\]|\\.)*'/, "", temp);
  # Count braces (treat arrays similarly by converting [ ])
  # Track both { } and [ ] depths using a single counter approach; arrays can nest in objects.
  openCurlies = gsub(/{/, "&", temp);
  closeCurlies = gsub(/}/, "&", temp);
  openSquares = gsub(/\[/, "&", temp);
  closeSquares = gsub(/\]/, "&", temp);
  braceDepth += (openCurlies + openSquares) - (closeCurlies + closeSquares);
  if (braceDepth == 0) {
    arr[++idx] = obj;
    capturing = 0;
  }
  next;
}
END {
  dest = (outFile != "" ? outFile : "/dev/stdout");
  print "[" > dest;
  for (i = 1; i <= idx; i++) {
    raw = arr[i];
    fixed = fixObject(raw);
    if (i > 1) printf(",\n") > dest;
    printf("%s", fixed) > dest;
  }
  print "\n]" > dest;
}
  dest = (outFile != "" ? outFile : "/dev/stdout");
  print "[" > dest;
  for (i = 1; i <= idx; i++) {
    raw = arr[i];
    fixed = fixObject(raw);
    if (i > 1) printf(",\n") > dest;
    printf("%s", fixed) > dest;
  }
  print "\n]" > dest;
}
# --- Helper functions ---
function trim(s)      { sub(/^\s+/,"",s); sub(/\s+$/ ,"",s); return s }
function rtrim(s)     { sub(/\s+$/, "", s); return s }
function ltrim(s)     { sub(/^\s+/, "", s); return s }
function json_escape(s,    t) {
  gsub(/\\/, "\\\\", s);
  gsub(/"/, "\\\"", s);
  return s;
}
function fixObject(obj,    lines,n,db,cslStarted,cslDone,cslLines,line,j,startLine,val,after,startIdx,endIdx,lastContent,k) {
  n = split(obj, lines, /\n/);
  db = ""; cslStarted=0; cslDone=0; cslLines="";
  for (j=1; j<=n; j++) {
    line = lines[j];
    if (db == "") {
      if (match(line, /"db"[[:space:]]*:[[:space:]]*"([^"]+)"/, m)) db = m[1];
    }
    if (!cslStarted) {
      if (match(line, /"csl"[[:space:]]*:[[:space:]]*"(.*)$/ , m)) {
        cslStarted=1;
        val = m[1];
        if (val == "(") { val=""; } else {
          sub(/^\(/,"", val); # remove leading (
        }
        # If line already contains closing quote of value (unlikely in malformed multi-line), handle
        if (index(val, "\"")>0) {
          # strip after first closing quote
          split(val, tmp, "\"");
          val = tmp[1];
          cslDone=1;
        }
        if (val != "") cslLines = (cslLines==""?val:cslLines"\n"val);
        continue;
      }
    } else if (!cslDone) {
      # Detect terminal line containing )"}
      if (match(line, /\)[[:space:]]*"}/)) {
        # Extract portion before )"}
        sub(/"}.*/, "", line);
        sub(/\)[[:space:]]*$/, "", line);
        line = gensub(/^,/, "", 1, line);
        line = trim(line);
        if (line != "" && line != ",") cslLines = (cslLines==""?line:cslLines"\n"line);
        cslDone=1;
        continue;
      }
      # Common pattern: a line with just a comma prior to final )"}
      if (match(line, /^[[:space:]]*,[[:space:]]*$/)) continue;
      # Regular middle line
      line = rtrim(line);
      cslLines = (cslLines==""?line:cslLines"\n"line);
    }
  }
  # Clean leading/trailing parentheses if still present overall
  cslLines = trim(cslLines);
  sub(/^\(/, "", cslLines);
  sub(/\)$/, "", cslLines);
  cslLines = trim(cslLines);
  # Collapse all internal whitespace (newlines, tabs, multiple spaces) into single spaces
  gsub(/\n+/, " ", cslLines);
  gsub(/[\t ]+/, " ", cslLines);
  cslLines = trim(cslLines);
  cslLines = json_escape(cslLines);
  if (db == "") return obj; # fallback
  return "{\"db\":\"" db "\",\"csl\":\"" cslLines "\"}";
}
function trim(s)      { sub(/^\s+/,"",s); sub(/\s+$/ ,"",s); return s }
function rtrim(s)     { sub(/\s+$/, "", s); return s }
function ltrim(s)     { sub(/^\s+/, "", s); return s }
function json_escape(s,    t) {
  gsub(/\\/, "\\\\", s);
  gsub(/"/, "\\\"", s);
  return s;
}
function fixObject(obj,    lines,n,db,cslStarted,cslDone,cslLines,line,j,startLine,val,after,startIdx,endIdx,lastContent,k) {
  n = split(obj, lines, /\n/);
  db = ""; cslStarted=0; cslDone=0; cslLines="";
  for (j=1; j<=n; j++) {
    line = lines[j];
    if (db == "") {
      if (match(line, /"db"[[:space:]]*:[[:space:]]*"([^"]+)"/, m)) db = m[1];
    }
    if (!cslStarted) {
      if (match(line, /"csl"[[:space:]]*:[[:space:]]*"(.*)$/ , m)) {
        cslStarted=1;
        val = m[1];
        if (val == "(") { val=""; } else {
          sub(/^\(/,"", val); # remove leading (
        }
        # If line already contains closing quote of value (unlikely in malformed multi-line), handle
        if (index(val, "\"")>0) {
          # strip after first closing quote
          split(val, tmp, "\"");
          val = tmp[1];
          cslDone=1;
        }
        if (val != "") cslLines = (cslLines==""?val:cslLines"\n"val);
        continue;
      }
    } else if (!cslDone) {
      # Detect terminal line containing )"}
      if (match(line, /\)[[:space:]]*"}/)) {
        # Extract portion before )"}
        sub(/"}.*/, "", line);
        sub(/\)[[:space:]]*$/, "", line);
        line = gensub(/^,/, "", 1, line);
        line = trim(line);
        if (line != "" && line != ",") cslLines = (cslLines==""?line:cslLines"\n"line);
        cslDone=1;
        continue;
      }
      # Common pattern: a line with just a comma prior to final )"}
      if (match(line, /^[[:space:]]*,[[:space:]]*$/)) continue;
      # Regular middle line
      line = rtrim(line);
      cslLines = (cslLines==""?line:cslLines"\n"line);
    }
  }
  # Clean leading/trailing parentheses if still present overall
  cslLines = trim(cslLines);
  sub(/^\(/, "", cslLines);
  sub(/\)$/, "", cslLines);
  cslLines = trim(cslLines);
  # Collapse all internal whitespace (newlines, tabs, multiple spaces) into single spaces
  gsub(/\n+/, " ", cslLines);
  gsub(/[\t ]+/, " ", cslLines);
  cslLines = trim(cslLines);
  cslLines = json_escape(cslLines);
  if (db == "") return obj; # fallback
  return "{\"db\":\"" db "\",\"csl\":\"" cslLines "\"}";
}

 