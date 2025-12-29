/**
 * SidebarToggle Hook
 *
 * Manages responsive sidebar toggle functionality for mobile/tablet views.
 * Handles the toggle-sidebar custom event to show/hide the sidebar.
 */

const SidebarToggle = {
  mounted() {
    this.sidebar = document.getElementById('sidebar');
    this.overlay = document.getElementById('sidebar-overlay');

    // Listen for toggle-sidebar events
    this.handleToggle = this.handleToggle.bind(this);
    window.addEventListener('toggle-sidebar', this.handleToggle);

    // Close sidebar on escape key
    this.handleEscape = this.handleEscape.bind(this);
    window.addEventListener('keydown', this.handleEscape);

    // Close sidebar when window resizes to desktop
    this.handleResize = this.handleResize.bind(this);
    window.addEventListener('resize', this.handleResize);
  },

  destroyed() {
    window.removeEventListener('toggle-sidebar', this.handleToggle);
    window.removeEventListener('keydown', this.handleEscape);
    window.removeEventListener('resize', this.handleResize);
  },

  handleToggle() {
    if (this.sidebar && this.overlay) {
      const isOpen = this.sidebar.classList.contains('sidebar-open');

      if (isOpen) {
        this.closeSidebar();
      } else {
        this.openSidebar();
      }
    }
  },

  openSidebar() {
    this.sidebar.classList.add('sidebar-open');
    this.overlay.classList.remove('hidden');
    document.body.style.overflow = 'hidden';
  },

  closeSidebar() {
    this.sidebar.classList.remove('sidebar-open');
    this.overlay.classList.add('hidden');
    document.body.style.overflow = '';
  },

  handleEscape(e) {
    if (e.key === 'Escape' && this.sidebar.classList.contains('sidebar-open')) {
      this.closeSidebar();
    }
  },

  handleResize() {
    // Close mobile sidebar when resizing to tablet/desktop
    if (window.innerWidth >= 768 && this.sidebar.classList.contains('sidebar-open')) {
      this.closeSidebar();
    }
  }
};

export default SidebarToggle;
