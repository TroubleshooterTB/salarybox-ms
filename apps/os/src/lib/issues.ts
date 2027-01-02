// The issue ladder: a problem goes to your head first (level 1), then the GM (2), then the MD (3 and 4).
// It moves up by itself when it sits too long at a level, and everyone sees how far problems had to travel.
export interface IssueRow {
  id: string; number: string; title: string; body: string | null; area: string; level: number; level_since: string;
  status: 'open' | 'resolved'; order_id: string | null; order_number: string | null; raised_by: string; raised_by_name: string | null;
  raised_at: string; owner_id: string | null; owner_name: string | null; resolved_by_name: string | null; resolved_at: string | null;
  resolved_level: number | null; resolution: string | null; handler_label: string; can_handle: boolean; can_escalate: boolean;
  can_reopen: boolean; comments: number;
}
export interface IssueEvent { id: string; kind: string; body: string | null; level: number | null; auto: boolean; created_by_name: string | null; created_at: string }

export const AREAS: [string, string][] = [
  ['factory', 'Factory'], ['purchase', 'Purchase'], ['stores', 'Stores'], ['sales', 'Sales'], ['design', 'Design'], ['costing', 'Costing'],
  ['dispatch', 'Dispatch'], ['installation', 'Installation'], ['after_sales', 'After-sales'], ['accounts', 'Accounts'], ['hr', 'People and HR'],
  ['marketing', 'Marketing'], ['office', 'Office'], ['other', 'Something else'],
];
export const areaName = (a: string) => AREAS.find(([k]) => k === a)?.[1] || a;

export const LEVELS: Record<number, string> = { 1: 'Level 1 · your head', 2: 'Level 2 · GM', 3: 'Level 3 · MD', 4: 'Level 4 · MD and the board' };
export const levelTone = (l: number): 'neutral' | 'warn' | 'bad' => (l >= 3 ? 'bad' : l === 2 ? 'warn' : 'neutral');

export const EVENT_TEXT: Record<string, string> = {
  raised: 'Raised', escalated: 'Moved up', comment: 'Note', resolved: 'Solved', reopened: 'Opened again',
};
