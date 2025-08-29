
#  Kusto stress test

Issue queries loaded from a json file, with multiple patters and parameters to stress test.  Set concurrency levels

##  Run instructions

KUSTO_CLUSTER=https://xxx.z6.kusto.fabric.microsoft.com KUSTO_TOKEN=$(az account get-access-token --resource https://kusto.kusto.windows.net -o tsv --query accessToken) node index.js --file thread0.json --concurrency 2 --limit 2

### options
`--on-parse` - don't parse the response, so no additional latency is added to the app receiving bytes
 