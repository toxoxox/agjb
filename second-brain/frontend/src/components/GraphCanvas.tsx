// second-brain/frontend/src/components/GraphCanvas.tsx
import { useEffect, useRef, useState } from 'react';
import type { GraphEdgeItem, GraphNodeItem } from '../lib/api';

const TYPE_COLORS: Record<string, string> = {
  document: '#6366f1',
  decision: '#f59e0b',
  feature: '#10b981',
  problem: '#ef4444',
  task: '#3b82f6',
  idea: '#a855f7',
  research: '#06b6d4',
  person: '#ec4899',
  milestone: '#14b8a6',
  event: '#84cc16',
};

interface SimNode extends GraphNodeItem {
  x: number;
  y: number;
  vx: number;
  vy: number;
}

export function GraphCanvas({
  nodes,
  edges,
  onSelectNode,
}: {
  nodes: GraphNodeItem[];
  edges: GraphEdgeItem[];
  onSelectNode: (node: GraphNodeItem | null) => void;
}) {
  const canvasRef = useRef<HTMLCanvasElement | null>(null);
  const simRef = useRef<SimNode[]>([]);
  const [selectedId, setSelectedId] = useState<string | null>(null);

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    const width = canvas.clientWidth || 860;
    const height = canvas.clientHeight || 520;
    canvas.width = width;
    canvas.height = height;

    // Initialize deterministic radial layout
    const simNodes: SimNode[] = nodes.map((n, i) => {
      const angle = (i / Math.max(nodes.length, 1)) * Math.PI * 2;
      const radius = Math.min(width, height) * 0.32;
      return {
        ...n,
        x: width / 2 + Math.cos(angle) * radius + ((i % 3) - 1) * 24,
        y: height / 2 + Math.sin(angle) * radius + ((i % 5) - 2) * 18,
        vx: 0,
        vy: 0,
      };
    });
    simRef.current = simNodes;

    const nodeById = new Map(simNodes.map((n) => [n.id, n]));

    // Run 90 lightweight force-layout iterations synchronously for a clean static settle
    for (let iter = 0; iter < 90; iter++) {
      for (let i = 0; i < simNodes.length; i++) {
        for (let j = i + 1; j < simNodes.length; j++) {
          const a = simNodes[i];
          const b = simNodes[j];
          const dx = b.x - a.x || 0.1;
          const dy = b.y - a.y || 0.1;
          const dist = Math.sqrt(dx * dx + dy * dy) || 1;
          const force = 2200 / (dist * dist);
          const fx = (dx / dist) * force;
          const fy = (dy / dist) * force;
          a.vx -= fx;
          a.vy -= fy;
          b.vx += fx;
          b.vy += fy;
        }
      }

      for (const e of edges) {
        const s = nodeById.get(e.source_node_id);
        const t = nodeById.get(e.target_node_id);
        if (!s || !t) continue;
        const dx = t.x - s.x;
        const dy = t.y - s.y;
        const dist = Math.sqrt(dx * dx + dy * dy) || 1;
        const spring = (dist - 120) * 0.015;
        const fx = (dx / dist) * spring;
        const fy = (dy / dist) * spring;
        s.vx += fx;
        s.vy += fy;
        t.vx -= fx;
        t.vy -= fy;
      }

      for (const n of simNodes) {
        n.vx += (width / 2 - n.x) * 0.004;
        n.vy += (height / 2 - n.y) * 0.004;
        n.vx *= 0.82;
        n.vy *= 0.82;
        n.x = Math.max(48, Math.min(width - 48, n.x + n.vx));
        n.y = Math.max(36, Math.min(height - 36, n.y + n.vy));
      }
    }

    const ctx = canvas.getContext('2d');
    if (!ctx) return;

    const draw = () => {
      ctx.clearRect(0, 0, width, height);

      // Edges
      for (const e of edges) {
        const s = nodeById.get(e.source_node_id);
        const t = nodeById.get(e.target_node_id);
        if (!s || !t) continue;
        ctx.beginPath();
        ctx.moveTo(s.x, s.y);
        ctx.lineTo(t.x, t.y);
        ctx.strokeStyle = e.relation === 'contradicts' ? '#ef4444aa' : '#33415599';
        ctx.lineWidth = e.relation === 'contradicts' ? 2 : 1.1;
        ctx.stroke();
      }

      // Nodes
      for (const n of simNodes) {
        const color = TYPE_COLORS[n.type] || '#94a3b8';
        const isSelected = n.id === selectedId;
        ctx.beginPath();
        ctx.arc(n.x, n.y, isSelected ? 9 : 6.5, 0, Math.PI * 2);
        ctx.fillStyle = color;
        ctx.fill();
        if (isSelected) {
          ctx.strokeStyle = '#ffffff';
          ctx.lineWidth = 2;
          ctx.stroke();
        }
        ctx.font = '11px Inter, sans-serif';
        ctx.fillStyle = '#cbd5e1';
        ctx.fillText(n.label.slice(0, 26), n.x + 10, n.y + 4);
      }
    };

    draw();
  }, [nodes, edges, selectedId]);

  const handleClick = (e: React.MouseEvent<HTMLCanvasElement>) => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    const rect = canvas.getBoundingClientRect();
    const x = e.clientX - rect.left;
    const y = e.clientY - rect.top;

    const hit = simRef.current.find((n) => Math.hypot(n.x - x, n.y - y) <= 14);
    setSelectedId(hit ? hit.id : null);
    onSelectNode(hit || null);
  };

  if (nodes.length === 0) {
    return (
      <div className="flex h-[480px] items-center justify-center rounded-lg border border-[#1f2430] bg-[#101319] text-sm text-zinc-500">
        No graph entities yet. Ingest documents or record decisions to populate the knowledge graph.
      </div>
    );
  }

  return (
    <canvas
      ref={canvasRef}
      onClick={handleClick}
      className="h-[500px] w-full cursor-pointer rounded-lg border border-[#1f2430] bg-[#0e1117]"
    />
  );
}
