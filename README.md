# PIA Server Speed Benchmark

A Bash utility for identifying the fastest-performing **Private Internet Access (PIA) OpenVPN servers** based on actual download throughput rather than ping latency.

The script benchmarks PIA's available US VPN endpoints using a two-stage testing process. It first performs a quick throughput screening of all discovered US servers, then conducts more extensive download tests against the five best-performing candidates.

The goal is to identify VPN endpoints that deliver high download speeds with consistent performance, helping users select an optimal PIA server for their OpenVPN client.

## Features

- **US Servers Only:** Automatically discovers and tests US OpenVPN configurations.
- **Two-Stage Benchmarking:** Screens all US endpoints before performing detailed tests against the top five candidates.
- **Real Download Measurements:** Measures actual download throughput rather than relying on ICMP latency.
- **Consistency Analysis:** Calculates median, minimum, maximum, and speed variation.
- **Automatic Ranking:** Ranks finalists by median download throughput.
- **CSV Export:** Saves benchmark results for historical comparison and analysis.
- **Graceful Interruption:** Supports Ctrl+C with controlled OpenVPN process termination and cleanup.
- **Credential Protection:** Prompts for PIA credentials at runtime rather than storing them in the script.
- **Independent Operation:** Runs its own OpenVPN connections without requiring changes to an existing pfSense VPN configuration.

## How It Works

The benchmark uses two testing phases.

### Phase 1: Initial Screening

Every discovered US PIA OpenVPN endpoint is tested.

| Parameter | Value |
|---|---:|
| Servers tested | All discovered US servers |
| Download size | 5 MB |
| Tests per server | 1 |
| Connection timeout | 30 seconds |
| Download timeout | 15 seconds |

Each server's measured download throughput is recorded and ranked.

The five fastest candidates advance to Phase 2.

### Phase 2: Detailed Benchmarking

The top five candidates undergo additional download testing.

| Parameter | Value |
|---|---:|
| Servers tested | Top 5 |
| Download size | 50 MB |
| Tests per server | 3 |
| Connection timeout | 30 seconds |
| Download timeout | 60 seconds |

The script calculates the following metrics for each finalist:

- **Median:** Middle download throughput measurement. Used as the primary ranking metric.
- **Minimum:** Lowest measured throughput.
- **Maximum:** Highest measured throughput.
- **Spread:** Percentage difference between maximum and minimum throughput relative to the median.

### Final Ranking

Servers are ranked using:

1. Highest median download throughput.
2. Lowest percentage speed variation as a tie-breaker.

A server with slightly lower throughput but significantly more consistent performance may be a better choice for a permanent VPN connection.

## Requirements

The script requires:

- Linux operating system.
- Bash 4 or newer.
- Root privileges (`sudo`).
- Private Internet Access subscription.
- Internet connectivity.
- OpenVPN.
- curl.
- unzip.
- iproute2.
- awk.
- sort.
- ps.

### Debian / Ubuntu

```bash
sudo apt update

sudo apt install -y \
    openvpn \
    curl \
    unzip \
    iproute2 \
    gawk \
    coreutils \
    procps
```

### RHEL / Rocky Linux / AlmaLinux

```bash
sudo dnf install -y \
    openvpn \
    curl \
    unzip \
    iproute \
    gawk \
    coreutils \
    procps-ng
```

## Installation

Clone the repository:

```bash
git clone https://github.com/YOUR_USERNAME/pia-speedtest.git

cd pia-speedtest
```

Make the script executable:

```bash
chmod +x pia-speedtest.sh
```

## Usage

Run the benchmark with:

```bash
sudo ./pia-speedtest.sh
```

The script will prompt for your PIA username and password.

Credentials are written to a temporary authentication file with restricted permissions and removed during cleanup.

**Note:** PIA account credentials used for OpenVPN authentication may differ from your normal PIA website login credentials.

## Example Output

The following is an illustrative example of the final benchmark output:

```text
================================================
 FINAL PIA US SERVER RANKINGS
================================================

RANK  REGION                         MEDIAN       MIN       MAX     SPREAD
--------------------------------------------------------------------------
1     us_new_york                    625.00    610.00    640.00      4.80%
2     us_washington_dc               615.00    608.00    622.00      2.28%
3     us_chicago                     580.00    490.00    680.00     32.76%
4     us_atlanta                     550.00    540.00    560.00      3.64%
5     us_boston                      525.00    510.00    540.00      5.71%

================================================
 FASTEST PIA US SERVER
================================================

Region:       us_new_york
Exit IP:      198.51.100.10
Median speed: 625.00 Mbps
Minimum:      610.00 Mbps
Maximum:      640.00 Mbps
Variation:    4.80%

CSV saved: ./pia-speedtest-20261208-120000.csv

Benchmark completed successfully.
```

*Example values are illustrative and do not represent actual PIA server measurements.*

## CSV Results

Each completed benchmark generates a timestamped CSV file in the current working directory.

Example:

```text
pia-speedtest-YYYYMMDD-HHMMSS.csv
```

The CSV includes:

| Column | Description |
|---|---|
| Rank | Final server ranking |
| Region | PIA OpenVPN region identifier |
| Median_Mbps | Median download throughput |
| Min_Mbps | Minimum measured throughput |
| Max_Mbps | Maximum measured throughput |
| Spread_Percent | Throughput variation percentage |
| Exit_IP | PIA VPN exit IP address |

These files can be retained for historical comparisons and performance analysis.

## Configuration

Benchmark parameters can be adjusted near the beginning of `pia-speedtest.sh`.

```bash
SCREEN_URL="https://speed.cloudflare.com/__down?bytes=5000000"
FINAL_URL="https://speed.cloudflare.com/__down?bytes=50000000"

FINALISTS=5
FINAL_TESTS=3

CONNECT_TIMEOUT=30
SCREEN_TIMEOUT=15
FINAL_TIMEOUT=60
```

| Variable | Purpose |
|---|---|
| SCREEN_URL | Initial screening download |
| FINAL_URL | Detailed benchmark download |
| FINALISTS | Number of servers advancing to Phase 2 |
| FINAL_TESTS | Number of detailed tests per finalist |
| CONNECT_TIMEOUT | Maximum VPN connection time |
| SCREEN_TIMEOUT | Maximum screening download time |
| FINAL_TIMEOUT | Maximum detailed download time |

Increasing the download sizes and repetition counts can improve measurement reliability, but will increase total benchmark duration and bandwidth consumption.

## Interrupting the Benchmark

The script supports Ctrl+C during either testing phase.

When interrupted, it:

1. Stops the current benchmark operation.
2. Sends a termination signal to its own OpenVPN process.
3. Waits for graceful shutdown.
4. Escalates termination if necessary.
5. Removes temporary authentication and configuration files.
6. Exits without intentionally terminating unrelated OpenVPN connections.

If OpenVPN must be forcefully terminated, normal VPN route cleanup may not execute. Verify network routing afterward.

## Understanding the Results

### Throughput vs. Latency

Traditional VPN server selection often prioritizes ping response times.

However, low latency does not necessarily mean high download throughput.

This benchmark prioritizes actual download performance, which is more relevant when selecting a VPN endpoint for bandwidth-intensive workloads.

### Server Congestion

PIA does not expose a reliable public real-time server utilization metric through this benchmark.

Measured throughput is therefore used as a practical performance indicator.

Actual results can be influenced by:

- VPN server load.
- Geographic distance.
- Network routing and peering.
- ISP congestion.
- Encryption and CPU performance.
- Download test infrastructure.
- Time of day.

The benchmark measures end-to-end performance, not PIA's internal server utilization.

### Repeatability

For more meaningful comparisons, run the benchmark at different times of day.

Peak-hour testing can help identify endpoints whose performance degrades under heavier network demand.

## Intended Use

This utility is particularly useful for:

- Selecting an optimal PIA OpenVPN endpoint.
- Evaluating VPN throughput across geographic regions.
- Comparing VPN performance over time.
- Identifying inconsistent VPN endpoints.
- Selecting a preferred endpoint for pfSense OpenVPN configuration.

The script operates independently of pfSense and does not modify existing VPN configurations.

## Limitations

- Only US OpenVPN configurations are tested.
- Initial screening uses a single download measurement per endpoint.
- Only the five fastest screening candidates receive detailed testing.
- A fast initial screening result does not guarantee the server will remain among the fastest during detailed testing.
- Results depend on external download infrastructure and current network conditions.
- The benchmark does not directly measure PIA server utilization or concurrent user counts.
- OpenVPN performance may differ from WireGuard performance.

## License

MIT License

See [LICENSE](LICENSE) for details.

## Disclaimer

This is an independent utility and is not affiliated with, endorsed by, or supported by Private Internet Access (PIA).

Private Internet Access and related trademarks belong to their respective owners.

Use at your own discretion.
