/**
 * Custom LiveView Hooks
 *
 * This file exports all custom hooks for use in the LiveSocket configuration.
 * Each hook should be imported and exported here for centralized management.
 */

import FileDownload from './file_download';
import PaymentAlerts from './payment_alerts';
import RevenueChart from './revenue_chart';
import SidebarToggle from './sidebar_toggle';

// Export all hooks as a single object
const Hooks = {
  FileDownload,
  PaymentAlerts,
  RevenueChart,
  SidebarToggle
};

export default Hooks;
