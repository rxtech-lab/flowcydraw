package migrations

import (
	"database/sql"
	_ "embed"
	"strings"
)

//go:embed 001.sql
var schema string

func Apply(db *sql.DB) error {
	tx, e := db.Begin()
	if e != nil {
		return e
	}
	defer tx.Rollback()
	for _, q := range strings.Split(schema, ";") {
		if strings.TrimSpace(q) != "" {
			if _, e = tx.Exec(q); e != nil {
				return e
			}
		}
	}
	return tx.Commit()
}
