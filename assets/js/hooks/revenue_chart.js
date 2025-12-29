/**
 * RevenueChart Hook
 *
 * Renders a revenue trend sparkline using Chart.js.
 * Expects data-revenue attribute with JSON array of daily revenue data.
 *
 * Data format: [{ date: "2024-12-20", total: 15000, count: 5 }, ...]
 */
import Chart from "../../vendor/chart";

const RevenueChart = {
  chart: null,

  mounted() {
    this.initChart();

    // Handle updates from LiveView
    this.handleEvent("update_chart", ({ data }) => {
      this.updateChart(data);
    });
  },

  updated() {
    // Re-read data attribute when element updates
    const newData = this.getChartData();
    if (newData && newData.length > 0) {
      this.updateChart(newData);
    }
  },

  destroyed() {
    if (this.chart) {
      this.chart.destroy();
      this.chart = null;
    }
  },

  getChartData() {
    const dataAttr = this.el.dataset.revenue;
    if (!dataAttr) return [];

    try {
      return JSON.parse(dataAttr);
    } catch (e) {
      console.error("Failed to parse revenue data:", e);
      return [];
    }
  },

  initChart() {
    const canvas = this.el.querySelector("canvas") || this.el;
    if (!canvas || canvas.tagName !== "CANVAS") {
      console.error("RevenueChart: No canvas element found");
      return;
    }

    const data = this.getChartData();
    const ctx = canvas.getContext("2d");

    // Get computed styles for theming
    const computedStyle = getComputedStyle(document.documentElement);
    const primaryColor = computedStyle.getPropertyValue('--color-primary').trim() || '#a855f7';
    const textColor = computedStyle.getPropertyValue('--color-base-content').trim() || '#e5e7eb';

    this.chart = new Chart(ctx, {
      type: "line",
      data: {
        labels: data.map(d => this.formatDate(d.date)),
        datasets: [{
          label: "Revenue",
          data: data.map(d => d.total / 100), // Convert pesewas to cedis
          borderColor: primaryColor,
          backgroundColor: this.createGradient(ctx, primaryColor),
          borderWidth: 2,
          fill: true,
          tension: 0.4,
          pointRadius: 0,
          pointHoverRadius: 4,
          pointHoverBackgroundColor: primaryColor,
          pointHoverBorderColor: "#fff",
          pointHoverBorderWidth: 2,
        }]
      },
      options: {
        responsive: true,
        maintainAspectRatio: false,
        interaction: {
          intersect: false,
          mode: "index",
        },
        plugins: {
          legend: {
            display: false,
          },
          tooltip: {
            enabled: true,
            backgroundColor: "rgba(0, 0, 0, 0.8)",
            titleColor: "#fff",
            bodyColor: "#fff",
            padding: 12,
            displayColors: false,
            callbacks: {
              title: (items) => {
                if (items.length > 0) {
                  const idx = items[0].dataIndex;
                  return data[idx]?.date || "";
                }
                return "";
              },
              label: (context) => {
                const idx = context.dataIndex;
                const revenue = data[idx]?.total || 0;
                const count = data[idx]?.count || 0;
                return [
                  `Revenue: GH₵ ${(revenue / 100).toLocaleString("en-GH", { minimumFractionDigits: 2 })}`,
                  `Transactions: ${count}`
                ];
              }
            }
          }
        },
        scales: {
          x: {
            display: false,
            grid: {
              display: false,
            }
          },
          y: {
            display: false,
            grid: {
              display: false,
            },
            beginAtZero: true,
          }
        }
      }
    });
  },

  updateChart(newData) {
    if (!this.chart) {
      this.initChart();
      return;
    }

    this.chart.data.labels = newData.map(d => this.formatDate(d.date));
    this.chart.data.datasets[0].data = newData.map(d => d.total / 100);
    this.chart.update("none"); // Disable animation for updates
  },

  createGradient(ctx, color) {
    const gradient = ctx.createLinearGradient(0, 0, 0, ctx.canvas.height);
    gradient.addColorStop(0, this.hexToRgba(color, 0.3));
    gradient.addColorStop(1, this.hexToRgba(color, 0.0));
    return gradient;
  },

  hexToRgba(hex, alpha) {
    // Handle CSS color variables or hex
    if (hex.startsWith("#")) {
      const r = parseInt(hex.slice(1, 3), 16);
      const g = parseInt(hex.slice(3, 5), 16);
      const b = parseInt(hex.slice(5, 7), 16);
      return `rgba(${r}, ${g}, ${b}, ${alpha})`;
    }
    // Fallback for CSS color values
    return `rgba(168, 85, 247, ${alpha})`; // Purple fallback
  },

  formatDate(dateStr) {
    if (!dateStr) return "";
    const date = new Date(dateStr);
    return date.toLocaleDateString("en-GH", { weekday: "short" });
  }
};

export default RevenueChart;
