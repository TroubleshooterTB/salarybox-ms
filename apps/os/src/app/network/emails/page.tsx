'use client';

// Mail from dealers and franchises, read from the partners mailbox.
import MailList from '@/components/os/MailList';

export default function EmailsPage() { return <MailList kind="partners" />; }
