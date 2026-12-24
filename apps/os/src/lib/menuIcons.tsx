// An icon for every work area and for the personal pages, so the menu and My day can be scanned at a glance.
import {
  Briefcase, Calculator, CalendarCheck, ClipboardList, Factory, FileText, Handshake, Headphones, Home, Landmark,
  Lightbulb, Megaphone, Package, PenTool, Search, Settings, ShoppingCart, Truck, User, Users, Warehouse, BarChart3,
  CheckCheck, UsersRound, PartyPopper, BadgeCheck, Eye,
} from 'lucide-react';
import type { LucideIcon } from 'lucide-react';

export const AREA_ICON: Record<string, LucideIcon> = {
  sales: Briefcase, orders: ClipboardList, products: Package, design: PenTool, costing: Calculator, factory: Factory, purchase: ShoppingCart,
  stores: Warehouse, dispatch: Truck, accounts: Landmark, service: Headphones, marketing: Megaphone, partners: Handshake,
  hr: Users, office: FileText, reports: BarChart3, admin: Settings, tasks: CalendarCheck,
};
export const PAGE_ICON: Record<string, LucideIcon> = { '/home': Home, '/orders/tasks': CalendarCheck, '/me': User, '/me/role': BadgeCheck, '/noticed': Eye, '/ideas': Lightbulb, '/approvals': CheckCheck, '/team': UsersRound, '/me/team': PartyPopper, '/search': Search };
export { Package };
