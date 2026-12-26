package engine

import "fmt"

func probeTestConfig(port int) string {
	return fmt.Sprintf(`mode: rule
proxies:
  - {name: leaf, type: http, server: 127.0.0.1, port: %d}
  - {name: outside, type: direct}
proxy-groups:
  - {name: probe-group, type: select, proxies: [leaf]}
rules:
  - MATCH,REJECT
`, port)
}
