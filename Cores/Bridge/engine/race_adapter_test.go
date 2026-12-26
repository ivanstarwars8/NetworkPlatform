package engine

import (
	"fmt"
	"strings"
)

func probeTestConfig(port int) string {
	return fmt.Sprintf(`{"outbounds":[
 {"tag":"outside","protocol":"blackhole"},
 {"tag":"leaf","protocol":"http","settings":{"servers":[{"address":"127.0.0.1","port":%d}]}}
 ],"routing":{"balancers":[{"tag":"probe-group","selector":["leaf"],"strategy":{"type":"random"}}],
 "rules":[{"type":"field","network":"tcp,udp","outboundTag":"outside"}]}}`, port)
}

func probeBenchConfig(ports []int) string {
	var leaves []string
	for i, port := range ports {
		leaves = append(leaves, fmt.Sprintf(`{"tag":"leaf-%d","protocol":"http","settings":{"servers":[{"address":"127.0.0.1","port":%d}]}}`, i, port))
	}
	return fmt.Sprintf(`{"outbounds":[{"tag":"outside","protocol":"blackhole"},%s],
 "routing":{"balancers":[{"tag":"probe-group","selector":["leaf-"],"strategy":{"type":"random"}}],
 "rules":[{"type":"field","network":"tcp,udp","outboundTag":"outside"}]}}`, strings.Join(leaves, ","))
}
