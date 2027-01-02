// Package studio coordinates persistent work across the Agency clients.
// The public wire structs deliberately contain no API keys or device secrets.
package studio

type State struct {
	Version      int        `json:"version"`
	Rev          int64      `json:"rev"`
	Host         string     `json:"host"`
	LocalOnly    bool       `json:"localOnly"`
	DefaultModel string     `json:"defaultModel,omitempty"`
	Presets      []Preset   `json:"presets"`
	Rooms        []Room     `json:"rooms"`
	Jobs         []Job      `json:"jobs"`
	Events       []Event    `json:"events"`
	Decisions    []Decision `json:"decisions"`
	Profiles     []Profile  `json:"profiles"`
	Devices      []Device   `json:"devices"`
	Agents       []Agent    `json:"agents"`
	Schedules    []Schedule `json:"schedules"`
}

type Preset struct {
	ID          string   `json:"id"`
	Name        string   `json:"name"`
	Summary     string   `json:"summary"`
	Access      []string `json:"access"`
	Version     int      `json:"version"`
	Roles       []Role   `json:"roles"`
	Edges       [][]int  `json:"edges"`
	Kind        string   `json:"kind"`
	Custom      bool     `json:"custom"`
	Trigger     string   `json:"trigger,omitempty"`
	Output      string   `json:"output,omitempty"`
	AdoptedFrom string   `json:"adoptedFrom,omitempty"`
}

type Role struct {
	ID       string  `json:"id"`
	Name     string  `json:"name"`
	Partners []Agent `json:"partners"`
	X        float64 `json:"x"`
	Y        float64 `json:"y"`
}

type Agent struct {
	Aliases []string `json:"aliases,omitempty"`
	ID      string   `json:"id"`
	Name    string   `json:"name"`
	Role    string   `json:"role"`
	Mission string   `json:"mission"`
	Tools   []string `json:"tools"`
	Model   string   `json:"model"`
	Voice   string   `json:"voice"`
	Memory  string   `json:"memory"`
	Prompt  string   `json:"prompt"`
	Skills  []string `json:"skills"`
	Effort  string   `json:"effort"`
	MCP     []string `json:"mcp"`
	Plugins []string `json:"plugins"`
	Data    []string `json:"data"`
}

type Room struct {
	ID      string   `json:"id"`
	Name    string   `json:"name"`
	Kind    string   `json:"kind"`
	Members []string `json:"members"`
	Preset  string   `json:"preset"`
	Created string   `json:"created"`
}

type Job struct {
	Adopted    string     `json:"adopted,omitempty"`
	GuestOnly  bool       `json:"guestOnly,omitempty"`
	Reserved   int        `json:"reserved"`
	TransferTo string     `json:"transferTo,omitempty"`
	TransferID string     `json:"transferID,omitempty"`
	ID         string     `json:"id"`
	Room       string     `json:"room"`
	Preset     string     `json:"preset"`
	Title      string     `json:"title"`
	Brief      string     `json:"brief"`
	Status     string     `json:"status"`
	Progress   int        `json:"progress"`
	Model      string     `json:"model"`
	Owner      string     `json:"owner"`
	Created    string     `json:"created"`
	Updated    string     `json:"updated"`
	Revision   int        `json:"revision"`
	Result     string     `json:"result"`
	Artifacts  []Artifact `json:"artifacts"`
	Parent     string     `json:"parent,omitempty"`
	Step       int        `json:"step"`
	Ticket     string     `json:"ticket,omitempty"`
	Budget     int        `json:"budget"`
	Spent      int        `json:"spent"`
	Estimate   float64    `json:"estimate"`
	Home       string     `json:"home,omitempty"`
	Source     string     `json:"source,omitempty"`
	Goals      []string   `json:"goals"`
}

type Artifact struct {
	ID     string `json:"id"`
	Name   string `json:"name"`
	Type   string `json:"type"`
	Size   int    `json:"size"`
	SHA256 string `json:"sha256"`
}

type Event struct {
	Seq       int64   `json:"seq"`
	ID        string  `json:"id"`
	At        string  `json:"at"`
	Job       string  `json:"job"`
	Room      string  `json:"room"`
	Kind      string  `json:"kind"`
	Actor     string  `json:"actor"`
	Target    string  `json:"target"`
	Text      string  `json:"text"`
	Progress  int     `json:"progress"`
	Artifact  string  `json:"artifact,omitempty"`
	Cause     string  `json:"cause,omitempty"`
	Model     string  `json:"model,omitempty"`
	Tokens    int     `json:"tokens,omitempty"`
	Cost      float64 `json:"cost,omitempty"`
	LatencyMs int64   `json:"latencyMs,omitempty"`
	Revision  int     `json:"revision,omitempty"`
	Origin    string  `json:"origin,omitempty"`
}

type Decision struct {
	ID      string `json:"id"`
	Job     string `json:"job"`
	Room    string `json:"room"`
	Title   string `json:"title"`
	Detail  string `json:"detail"`
	Before  string `json:"before"`
	After   string `json:"after"`
	Status  string `json:"status"`
	Created string `json:"created"`
	Kind    string `json:"kind,omitempty"`
	Cause   string `json:"cause,omitempty"`
	By      string `json:"by,omitempty"`
}

type Profile struct {
	BrowserLogin    bool    `json:"browserLogin,omitempty"`
	MaxOutput       int     `json:"maxOutput,omitempty"`
	ID              string  `json:"id"`
	Name            string  `json:"name"`
	Provider        string  `json:"provider"`
	Model           string  `json:"model"`
	BaseURL         string  `json:"baseURL"`
	Effort          string  `json:"effort"`
	EffectiveEffort string  `json:"effectiveEffort"`
	Local           bool    `json:"local"`
	Ready           bool    `json:"ready"`
	Context         int     `json:"context"`
	Concurrency     int     `json:"concurrency"`
	Tools           bool    `json:"tools"`
	InputPrice      float64 `json:"inputPrice"`
	OutputPrice     float64 `json:"outputPrice"`
}

type Device struct {
	ID      string   `json:"id"`
	Name    string   `json:"name"`
	Created string   `json:"created"`
	Revoked bool     `json:"revoked"`
	Rooms   []string `json:"rooms"`
	Owner   bool     `json:"owner"`
}

type Schedule struct {
	SourceJob     string `json:"sourceJob,omitempty"`
	SourceVersion int    `json:"sourceVersion,omitempty"`
	SourceGrant   string `json:"sourceGrant,omitempty"`
	LastJob       string `json:"lastJob,omitempty"`

	Cursor     int64  `json:"cursor,omitempty"`
	ID         string `json:"id"`
	Name       string `json:"name"`
	Preset     string `json:"preset"`
	Room       string `json:"room"`
	Brief      string `json:"brief"`
	Zone       string `json:"zone"`
	At         string `json:"at"`
	Interval   int    `json:"interval"`
	Paused     bool   `json:"paused"`
	Model      string `json:"model"`
	Trigger    string `json:"trigger"`
	Parent     string `json:"parent,omitempty"`
	QuietStart string `json:"quietStart,omitempty"`
	QuietEnd   string `json:"quietEnd,omitempty"`
	Budget     int    `json:"budget"`
	Last       string `json:"last,omitempty"`
	Notify     string `json:"notify,omitempty"`
	Owner      string `json:"owner,omitempty"`
}

type Action struct {
	ParentVersion int               `json:"parentVersion,omitempty"`
	Files         map[string]string `json:"files,omitempty"`
	Action        string            `json:"action"`
	ID            string            `json:"id,omitempty"`
	Room          string            `json:"room,omitempty"`
	Text          string            `json:"text,omitempty"`
	Preset        string            `json:"preset,omitempty"`
	Job           string            `json:"job,omitempty"`
	Target        string            `json:"target,omitempty"`
	Model         string            `json:"model,omitempty"`
	Actor         string            `json:"actor,omitempty"`
	Kind          string            `json:"kind,omitempty"`
	Name          string            `json:"name,omitempty"`
	Brief         string            `json:"brief,omitempty"`
	Members       []string          `json:"members,omitempty"`
	Approve       *bool             `json:"approve,omitempty"`
	Enabled       *bool             `json:"enabled,omitempty"`
	Definition    *Preset           `json:"definition,omitempty"`
	Schedule      *Schedule         `json:"schedule,omitempty"`
	Profile       *Profile          `json:"profile,omitempty"`
	Agent         *Agent            `json:"agent,omitempty"`
	Key           string            `json:"key,omitempty"`
	Cause         string            `json:"cause,omitempty"`
	Rooms         []string          `json:"rooms,omitempty"`
	Owner         bool              `json:"owner,omitempty"`
	Budget        int               `json:"budget,omitempty"`
	Version       int               `json:"version,omitempty"`
}

type Reply struct {
	ID     string   `json:"id"`
	Rev    int64    `json:"rev"`
	Token  string   `json:"token,omitempty"`
	Text   string   `json:"text,omitempty"`
	Models []string `json:"models,omitempty"`
}
