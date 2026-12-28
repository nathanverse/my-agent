package main

import (
	"context"
	"log"
	"os"

	"google.golang.org/adk/v2/agent"
	"google.golang.org/adk/v2/agent/llmagent"
	"google.golang.org/adk/v2/cmd/launcher"
	"google.golang.org/adk/v2/cmd/launcher/full"
	"google.golang.org/adk/v2/model/anthropicmodel"
)

func main() {
	ctx := context.Background()

	// Reads the API key from ANTHROPIC_API_KEY.
	model, err := anthropicmodel.NewModel(ctx, "claude-haiku-5-5", anthropicmodel.ClientConfig{})
	if err != nil {
		log.Fatalf("create model: %v", err)
	}

	assistant, err := llmagent.New(llmagent.Config{
		Name:        "assistant",
		Model:       model,
		Description: "A chat assistant.",
		Instruction: "You are a helpful assistant. Keep answers short and in plain text.",
	})
	if err != nil {
		log.Fatalf("create agent: %v", err)
	}

	config := &launcher.Config{
		AgentLoader: agent.NewSingleLoader(assistant),
	}

	l := full.NewLauncher()
	if err := l.Execute(ctx, config, os.Args[1:]); err != nil {
		log.Fatalf("run: %v\n\n%s", err, l.CommandLineSyntax())
	}
}
