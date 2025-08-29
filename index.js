const fs = require('fs');
const https = require('https');
const { URL } = require('url');
 
 
function parseArgs() {
  const args = process.argv.slice(2);
  const out = { concurrency: 1 };
  for (let i = 0; i < args.length; i++) {
    const a = args[i];
    if (a === '--file') out.file = args[++i];
    else if (a === '--concurrency') out.concurrency = parseInt(args[++i], 10);
    else if (a === '--limit') out.limit = parseInt(args[++i], 10);
    else if (a === '--debug') out.debug = true;
    else if (a === '--no-parse') out.noParse = true;
    else if (a === '--help' || a === '-h') out.help = true;
    else {
      console.error('Unknown arg', a);
      out.help = true;
    }
  }
  return out;
}
 
function usage() {
  console.log(`Usage: node index.js --file file.json [--concurrency N] [--limit N] [--debug] [--no-parse]\n` +
  `Env: KUSTO_CLUSTER=https://cluster ... KUSTO_TOKEN=...`);
}
 
async function main() {
  const opts = parseArgs();
  if (opts.help || !opts.file) { usage(); process.exit(opts.help ? 0 : 1); }
  const cluster = process.env.KUSTO_CLUSTER;
  const token = process.env.KUSTO_TOKEN;
  if (!cluster) { console.error('Missing env KUSTO_CLUSTER'); process.exit(1); }
  if (!token) { console.error('Missing env KUSTO_TOKEN'); process.exit(1); }
 
  let dataRaw;
  try { dataRaw = fs.readFileSync(opts.file, 'utf8'); } catch (e) { console.error('Read failed', e.message); process.exit(1); }
  let objects;
  try { objects = JSON.parse(dataRaw); } catch (e) { console.error('JSON parse failed', e.message); process.exit(1); }
  if (!Array.isArray(objects)) { console.error('Input must be JSON array'); process.exit(1); }
 
  if (opts.limit != null && !Number.isNaN(opts.limit) && opts.limit >= 0) {
    objects = objects.slice(0, opts.limit);
  }
 
  const clusterUrl = new URL(cluster);
  const endpoint = new URL('/v2/rest/query', clusterUrl).toString();
  // Reuse TCP connections via keep-alive
  const agent = new https.Agent({ keepAlive: true, maxSockets: opts.concurrency, keepAliveMsecs: 1000 });
 
  const queue = objects.map((body, idx) => ({ idx, body }));
  let active = 0, sent = 0, ok = 0, failed = 0;
  let fastest = null; // { execTime, dur, rows }
  let slowest = null; // { execTime, dur, rows }
  const startTime = Date.now();
 
  function next() {
    if (queue.length === 0) {
      if (active === 0) {
        const durationMs = Date.now() - startTime;
        const durationSec = durationMs / 1000;
        const tps = durationSec > 0 ? (sent / durationSec) : 0;
        console.error(`\n===== RUN SUMMARY =====`);
        if (fastest) {
          const fDurSec = (fastest.dur / 1000).toFixed(7);
          console.error(`Fastest: ExecutionTime(eventhouse)=${fastest.execTime!=null?fastest.execTime:'?'} duration(client)=${fDurSec} rows=${fastest.rows!=null?fastest.rows:'?'} (${fastest.respKB!=null?fastest.respKB:'?'}KB)`);
        } else {
          console.error(`Fastest: n/a`);
        }
        if (slowest) {
          const sDurSec = (slowest.dur / 1000).toFixed(7);
          console.error(`Slowest: ExecutionTime(eventhouse)=${slowest.execTime!=null?slowest.execTime:'?'} duration(client)=${sDurSec} rows=${slowest.rows!=null?slowest.rows:'?'} (${slowest.respKB!=null?slowest.respKB:'?'}KB)`);
        } else {
          console.error(`Slowest: n/a`);
        }
        console.error(`Requests: sent=${sent} ok=${ok} failed=${failed}`);
        console.error(`Duration: ${durationMs} ms (${durationSec.toFixed(3)} s)`);
        console.error(`Throughput: ${tps.toFixed(2)} req/s`);
        console.error(`=======================`);
        process.exit(failed ? 2 : 0);
      }
      return;
    }
    if (active >= opts.concurrency) return;
    const item = queue.shift();
    active++;
  runItem(item).finally(() => { active--; next(); });
    next();
  }
 
  function runItem(item) {
    sent++;
  // per-request progress now emitted after completion (success path)
  const bodyStr = JSON.stringify(item.body);
    return new Promise((resolve) => {
      const start = Date.now();
  const req = https.request(endpoint, {
        method: 'POST',
        headers: {
          'Authorization': `Bearer ${token}`,
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'Content-Length': Buffer.byteLength(bodyStr),
          'Connection': 'keep-alive'
        },
        agent
      }, (res) => {
        let resp = '';
        let respBytes = 0;
        if (!opts.noParse || opts.debug) {
          res.setEncoding('utf8');
          res.on('data', d => { resp += d; respBytes += Buffer.byteLength(d, 'utf8'); });
        } else {
          // Discard data to allow stream to drain quickly
          res.on('data', chunk => { if (chunk) respBytes += chunk.length; });
        }
        res.on('end', () => {
          const dur = Date.now() - start;
          const durSecStr = (dur / 1000).toFixed(7);
          const respKBStr = (respBytes / 1024).toFixed(1);
          if (res.statusCode >= 200 && res.statusCode < 300) {
            ok++;
            let rows = null, execTime = null;
            if (!opts.noParse) {
              try {
                const parsed = JSON.parse(resp);
                if (Array.isArray(parsed)) {
                  const dataTables = parsed.filter(f => f && f.FrameType === 'DataTable');
                  if (dataTables.length) {
                    const primary = dataTables.find(t => (t.TableKind === 'PrimaryResult' || t.TableName === 'PrimaryResult') && Array.isArray(t.Rows));
                    if (primary) rows = primary.Rows.length;
                    const qci = dataTables.find(t => t.TableKind === 'QueryCompletionInformation' || t.TableName === 'QueryCompletionInformation');
                    if (qci && Array.isArray(qci.Columns) && Array.isArray(qci.Rows)) {
                      const eventTypeNameIdx = qci.Columns.findIndex(c => c.ColumnName === 'EventTypeName');
                      const payloadIdx = qci.Columns.findIndex(c => c.ColumnName === 'Payload');
                      if (eventTypeNameIdx !== -1 && payloadIdx !== -1) {
                        for (const r of qci.Rows) {
                          if (r[eventTypeNameIdx] === 'QueryResourceConsumption') {
                            const payloadStr = r[payloadIdx];
                            if (typeof payloadStr === 'string') {
                              try {
                                const payloadObj = JSON.parse(payloadStr);
                                if (payloadObj && typeof payloadObj.ExecutionTime === 'number') execTime = payloadObj.ExecutionTime;
                              } catch (_) {}
                            }
                            break;
                          }
                        }
                      }
                    }
                  }
                }
                if (parsed && Array.isArray(parsed.PrimaryResults) && parsed.PrimaryResults[0] && Array.isArray(parsed.PrimaryResults[0].Rows)) {
                  rows = parsed.PrimaryResults[0].Rows.length;
                } else if (parsed && Array.isArray(parsed.Tables)) {
                  const primary = parsed.Tables.find(t => (t.Name === 'PrimaryResult' || t.TableName === 'PrimaryResult') && Array.isArray(t.Rows));
                  if (primary) rows = primary.Rows.length; else {
                    const firstData = parsed.Tables.find(t => Array.isArray(t.Rows) && !/QueryCompletion|QueryStatus|QueryProperties/i.test(t.Name || t.TableName || ''));
                    if (firstData) rows = firstData.Rows.length;
                  }
                } else if (parsed && parsed.DataTable && Array.isArray(parsed.DataTable.Rows)) {
                  rows = parsed.DataTable.Rows.length;
                }
                if (parsed && parsed.Statistics) {
                  if (parsed.Statistics.ExecutionTime) execTime = parsed.Statistics.ExecutionTime;
                  else if (parsed.Statistics.QueryCompletionTime) execTime = parsed.Statistics.QueryCompletionTime;
                }
                if (!execTime && parsed && parsed.ServerTime) execTime = parsed.ServerTime;
              } catch (_) {}
            }
            // Output ONLY: ExecutionTime elapsedMs rows
            const inFlightOther = Math.max(0, active - 1);
            console.log(`ExecutionTime(eventhouse)=${execTime!=null?execTime:'?'} duration(client)=${durSecStr} rows=${rows!=null?rows:'?'} (${respKBStr}KB) inFlightOther=${inFlightOther}`);
            // Track fastest/slowest by client elapsed duration (dur)
            if (!fastest || dur < fastest.dur) fastest = { execTime, dur, rows, respKB: respKBStr };
            if (!slowest || dur > slowest.dur) slowest = { execTime, dur, rows, respKB: respKBStr };
            if (opts.debug) {
              console.error(`RESP idx=${item.idx} status=${res.statusCode} body=`);
              console.error(resp);
            }
          } else {
            failed++;
            // Failed line with placeholders for serverTime/rows
            const inFlightOther = Math.max(0, active - 1);
            console.log(`ExecutionTime(eventhouse)=? duration(client)=${durSecStr} rows=? (${respKBStr}KB) inFlightOther=${inFlightOther}`);
            console.error(`ERR idx=${item.idx} status=${res.statusCode}`);
            if (opts.debug) {
              console.error(`RESP idx=${item.idx} status=${res.statusCode} body=`);
              console.error(resp);
            }
          }
          resolve();
        });
      });
      req.on('error', (err) => { failed++; console.error(`ERR idx=${item.idx} error=${err.message}`); resolve(); });
      req.write(bodyStr);
      req.end();
    });
  }
 
  next();
}
 
main().catch(e => { console.error(e); process.exit(1); });