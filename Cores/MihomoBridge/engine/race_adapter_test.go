package engine

import (
	"fmt"
	"strings"
)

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

func probeBenchConfig(ports []int) string {
	var leaves, tags []string
	for i, port := range ports {
		tag := fmt.Sprintf("leaf-%d", i)
		tags = append(tags, tag)
		leaves = append(leaves, fmt.Sprintf("  - {name: %s, type: http, server: 127.0.0.1, port: %d}", tag, port))
	}
	return fmt.Sprintf("mode: rule\nproxies:\n%s\nproxy-groups:\n  - {name: probe-group, type: select, proxies: [%s]}\nrules:\n  - MATCH,REJECT\n", strings.Join(leaves, "\n"), strings.Join(tags, ","))
}
