package engine

import (
	"context"
	"net"

	"github.com/metacubex/mihomo/adapter/outboundgroup"
	C "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel"
)

func (r *run) raceContext() context.Context { return context.Background() }

func (r *run) raceDialer(req raceRequest) (raceDial, bool) {
	proxies := tunnel.Proxies()
	p := proxies[req.Group]
	if p == nil || req.Group == builtinGroup {
		return nil, false
	}
	group, ok := p.Adapter().(outboundgroup.ProxyGroup)
	if !ok {
		return nil, false
	}
	members := make(map[string]C.Proxy)
	for _, leaf := range group.Proxies() {
		if _, nested := leaf.Adapter().(outboundgroup.ProxyGroup); nested {
			continue
		}
		switch leaf.Type() {
		case C.Direct, C.Reject, C.RejectDrop, C.Pass, C.PassRule, C.Compatible, C.Rematch, C.Dns:
			continue
		}
		members[leaf.Name()] = leaf
	}
	for _, member := range req.Members {
		if members[member.Tag] == nil {
			return nil, false
		}
	}
	return func(ctx context.Context, tag, address string) (net.Conn, error) {
		metadata := C.Metadata{NetWork: C.TCP, Type: C.INNER}
		if err := metadata.SetRemoteAddress(address); err != nil {
			return nil, err
		}
		return members[tag].DialContext(ctx, &metadata)
	}, true
}
