package engine

import "fmt"

func probeTestConfig(port int) string {
	return fmt.Sprintf(`{"outbounds":[
 {"tag":"outside","protocol":"blackhole"},
 {"tag":"leaf","protocol":"http","settings":{"servers":[{"address":"127.0.0.1","port":%d}]}}
 ],"routing":{"balancers":[{"tag":"probe-group","selector":["leaf"],"strategy":{"type":"random"}}],
 "rules":[{"type":"field","network":"tcp,udp","outboundTag":"outside"}]}}`, port)
}
