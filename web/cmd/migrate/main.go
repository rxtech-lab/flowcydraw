package main

import (
	"flowcydraw/internal/api"
	"log"
)

func main() {
	server, err := api.OpenConfigured()
	if err != nil {
		log.Fatal("Database initialization failed")
	}
	server.DB.Close()
}
