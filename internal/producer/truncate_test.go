package producer

import "testing"

func TestTruncate(t *testing.T) {
	cases := []struct {
		name string
		in   string
		n    int
		want string
	}{
		{"shorter than n untouched", "hello", 80, "hello"},
		{"exactly n untouched", "hello", 5, "hello"},
		{"trims surrounding whitespace first", "  hello  ", 80, "hello"},
		{"all multibyte runes", "日本語テスト", 3, "日本語"},
		{"n is zero", "hello", 0, ""},
		{"empty string", "", 10, ""},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			got := Truncate(c.in, c.n)
			if got != c.want {
				t.Errorf("Truncate(%q, %d) = %q, want %q", c.in, c.n, got, c.want)
			}
		})
	}
}
