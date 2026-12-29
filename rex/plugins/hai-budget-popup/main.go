// hai-budget-popup shows today's and this month's HAI spend as two big bars.
// It reads the same proxy API as hai-budget (HAI_PROXY_API_KEY, HAI_PROXY_URL),
// refreshes every 30 seconds and closes on any key.
package main

import (
	"encoding/json"
	"fmt"
	"math"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/charmbracelet/bubbles/spinner"
	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/harmonica"
	"github.com/charmbracelet/lipgloss"
	"github.com/lucasb-eyer/go-colorful"
)

const (
	refreshEvery = 30 * time.Second
	fps          = 60
	barHeight    = 3
)

type costs struct {
	CurrentDayEUR   float64 `json:"current_day_eur"`
	CurrentMonthEUR float64 `json:"current_month_eur"`
}

type caps struct {
	DailyLimitEUR       float64 `json:"daily_limit_eur"`
	MonthlyLimitEUR     float64 `json:"monthly_limit_eur"`
	MonthlyHardLimitEUR float64 `json:"monthly_hard_limit_eur"`
	PlanDisplay         string  `json:"plan_display"`
}

type budget struct {
	costs
	caps
	at time.Time
}

type budgetMsg struct {
	budget budget
	err    error
}

type frameMsg struct{}
type refreshMsg struct{}

var httpClient = &http.Client{Timeout: 5 * time.Second}

func get(baseURL, path, apiKey string, v any) error {
	req, err := http.NewRequest("GET", baseURL+path, nil)
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+apiKey)
	resp, err := httpClient.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("GET %s: HTTP %d", path, resp.StatusCode)
	}
	return json.NewDecoder(resp.Body).Decode(v)
}

func fetch() tea.Msg {
	apiKey := os.Getenv("HAI_PROXY_API_KEY")
	if apiKey == "" {
		return budgetMsg{err: fmt.Errorf("HAI_PROXY_API_KEY is not set")}
	}
	baseURL := os.Getenv("HAI_PROXY_URL")
	if baseURL == "" {
		baseURL = "http://127.0.0.1:6655"
	}
	var b budget
	if err := get(baseURL, "/client-api/v1/me/costs", apiKey, &b.costs); err != nil {
		return budgetMsg{err: err}
	}
	if err := get(baseURL, "/client-api/v1/me/caps", apiKey, &b.caps); err != nil {
		return budgetMsg{err: err}
	}
	b.at = time.Now()
	return budgetMsg{budget: b}
}

// meter is one bar; shown eases towards target with a spring.
type meter struct {
	shown, velocity, target float64
	spring                  harmonica.Spring
}

func newMeter() meter {
	return meter{spring: harmonica.NewSpring(harmonica.FPS(fps), 6.0, 0.9)}
}

func (m *meter) step() bool {
	m.shown, m.velocity = m.spring.Update(m.shown, m.velocity, m.target)
	if math.Abs(m.shown-m.target) < 0.0005 && math.Abs(m.velocity) < 0.001 {
		m.shown, m.velocity = m.target, 0
		return false
	}
	return true
}

type model struct {
	width, height  int
	budget         *budget
	err            error
	daily, monthly meter
	animating      bool
	spin           spinner.Model
}

func frame() tea.Cmd {
	return tea.Tick(time.Second/fps, func(time.Time) tea.Msg { return frameMsg{} })
}

func (m model) Init() tea.Cmd { return tea.Batch(fetch, m.spin.Tick) }

func ratio(used, limit float64) float64 {
	if limit <= 0 {
		return 0
	}
	return math.Max(0, used/limit)
}

func (m model) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	switch msg := msg.(type) {
	case tea.KeyMsg:
		return m, tea.Quit
	case tea.WindowSizeMsg:
		m.width, m.height = msg.Width, msg.Height
	case budgetMsg:
		next := tea.Tick(refreshEvery, func(time.Time) tea.Msg { return refreshMsg{} })
		m.err = msg.err
		if msg.err != nil {
			return m, next
		}
		b := msg.budget
		m.budget = &b
		m.daily.target = ratio(b.CurrentDayEUR, b.DailyLimitEUR)
		m.monthly.target = ratio(b.CurrentMonthEUR, b.MonthlyLimitEUR)
		if !m.animating {
			m.animating = true
			return m, tea.Batch(next, frame())
		}
		return m, next
	case refreshMsg:
		return m, fetch
	case frameMsg:
		moving := m.daily.step()
		moving = m.monthly.step() || moving
		m.animating = moving
		if moving {
			return m, frame()
		}
	case spinner.TickMsg:
		if m.budget == nil && m.err == nil {
			var cmd tea.Cmd
			m.spin, cmd = m.spin.Update(msg)
			return m, cmd
		}
	}
	return m, nil
}

var (
	accent  = lipgloss.Color("#B48EAD")
	muted   = lipgloss.Color("#6C7086")
	text    = lipgloss.Color("#CDD6F4")
	track   = colorful.Color{R: 0.19, G: 0.20, B: 0.27}
	stops   = []colorful.Color{hex("#A6E3A1"), hex("#F9E2AF"), hex("#FAB387"), hex("#F38BA8")}
	title   = lipgloss.NewStyle().Bold(true).Foreground(lipgloss.Color("#1E1E2E")).Background(accent).Padding(0, 1)
	label   = lipgloss.NewStyle().Bold(true).Foreground(text)
	dim     = lipgloss.NewStyle().Foreground(muted)
	box     = lipgloss.NewStyle().Border(lipgloss.RoundedBorder()).BorderForeground(accent).Padding(1, 3)
	errText = lipgloss.NewStyle().Foreground(lipgloss.Color("#F38BA8"))
)

func hex(s string) colorful.Color {
	c, _ := colorful.Hex(s)
	return c
}

// gradient is the colour at position t (0..1) along green → yellow → orange
// → red, mixed in OkLab.
func gradient(t float64) colorful.Color {
	t = math.Min(1, math.Max(0, t))
	n := float64(len(stops) - 1)
	i := int(math.Min(n-1, math.Floor(t*n)))
	return stops[i].BlendOkLab(stops[i+1], t*n-float64(i)).Clamped()
}

// bar draws a barHeight-row bar; the fill uses eighth blocks for a smooth edge.
func bar(r float64, width int) string {
	fill := math.Min(1, r) * float64(width)
	full := int(fill)
	part := []rune(" ▏▎▍▌▋▊▉")[int((fill-float64(full))*8)]
	var row strings.Builder
	for x := 0; x < width; x++ {
		c := gradient(float64(x) / float64(max(1, width-1)))
		cell := lipgloss.NewStyle().Background(lipgloss.Color(track.Hex()))
		switch {
		case x < full:
			row.WriteString(cell.Foreground(lipgloss.Color(c.Hex())).Render("█"))
		case x == full && part != ' ':
			row.WriteString(cell.Foreground(lipgloss.Color(c.Hex())).Render(string(part)))
		default:
			row.WriteString(cell.Render(" "))
		}
	}
	line := row.String()
	return strings.TrimSuffix(strings.Repeat(line+"\n", barHeight), "\n")
}

func section(name string, used, limit, shown float64, width int, note string) string {
	r := ratio(used, limit)
	pct := lipgloss.NewStyle().Bold(true).Foreground(lipgloss.Color(gradient(r).Hex())).
		Render(fmt.Sprintf("%3.0f%%", r*100))
	left := label.Render(name) + "  " + pct
	right := fmt.Sprintf("€%.2f %s €%.2f", used, dim.Render("of"), limit)
	head := left + strings.Repeat(" ", max(1, width-lipgloss.Width(left)-lipgloss.Width(right))) + right
	remaining := limit - used
	foot := dim.Render(fmt.Sprintf("€%.2f left", remaining))
	if remaining < 0 {
		foot = errText.Render(fmt.Sprintf("€%.2f over", -remaining))
	}
	if note != "" {
		foot += dim.Render(" · " + note)
	}
	return lipgloss.JoinVertical(lipgloss.Left, head, bar(shown, width), foot)
}

func (m model) View() string {
	if m.width == 0 {
		return ""
	}
	width := max(20, m.width-8)
	var body string
	switch {
	case m.budget != nil:
		b := m.budget
		note := ""
		if b.MonthlyHardLimitEUR > b.MonthlyLimitEUR {
			note = fmt.Sprintf("hard limit €%.0f", b.MonthlyHardLimitEUR)
		}
		monthly := section("This month", b.CurrentMonthEUR, b.MonthlyLimitEUR, m.monthly.shown, width, note)
		status := dim.Render("updated " + b.at.Format("15:04:05"))
		if m.err != nil {
			status = errText.Render("refresh failed: " + m.err.Error())
		}
		body = lipgloss.JoinVertical(lipgloss.Left,
			section("Today", b.CurrentDayEUR, b.DailyLimitEUR, m.daily.shown, width, ""),
			"",
			monthly,
			"",
			status+dim.Render(" · any key closes"),
		)
	case m.err != nil:
		body = errText.Width(width).Render("Couldn't read the budget: "+m.err.Error()) + "\n\n" + dim.Render("any key closes")
	default:
		body = m.spin.View() + dim.Render(" loading the budget…")
	}
	heading := title.Render("󰚩 HAI budget")
	if m.budget != nil && m.budget.PlanDisplay != "" {
		heading += " " + dim.Render(m.budget.PlanDisplay)
	}
	style := box
	if m.height < 19 {
		style = box.Padding(0, 3)
	}
	card := style.Render(lipgloss.JoinVertical(lipgloss.Left, heading, "", body))
	return lipgloss.Place(m.width, m.height, lipgloss.Center, lipgloss.Center, card)
}

func main() {
	spin := spinner.New(spinner.WithSpinner(spinner.Dot), spinner.WithStyle(lipgloss.NewStyle().Foreground(accent)))
	m := model{daily: newMeter(), monthly: newMeter(), spin: spin}
	if _, err := tea.NewProgram(m, tea.WithAltScreen()).Run(); err != nil {
		fmt.Fprintln(os.Stderr, "error:", err)
		os.Exit(1)
	}
}
