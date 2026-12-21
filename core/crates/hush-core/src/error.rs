use thiserror::Error;

/// Every way an operation on a `.hush` file can fail.
#[derive(Debug, Error)]
pub enum Error {
    #[error("mot de passe, fichier clé ou clé physique incorrect")]
    BadCredentials,
    #[error("ce coffre demande aussi : {0}")]
    FactorRequired(&'static str),
    #[error("ce fichier n'est pas un coffre Hush")]
    NotAHush,
    #[error("version du format non prise en charge ({0})")]
    UnsupportedVersion(u16),
    #[error("le fichier est abîmé : {0}")]
    Corrupt(String),
    #[error("le fichier a été modifié par un autre programme depuis son ouverture")]
    Conflict,
    #[error("le coffre est déjà ouvert par un autre programme")]
    Locked,
    #[error("introuvable : {0}")]
    NotFound(String),
    #[error("invalide : {0}")]
    Invalid(String),
    #[error("{0}")]
    Refused(String),
    /// The link has a waiting room: someone has to let you in.
    #[error("{0}")]
    Waiting(String),
    #[error(transparent)]
    Io(#[from] std::io::Error),
    #[error(transparent)]
    Json(#[from] serde_json::Error),
}

impl Error {
    /// A stable code for the app and scripts.
    pub fn code(&self) -> &'static str {
        match self {
            Error::BadCredentials => "bad_credentials",
            Error::FactorRequired(_) => "factor_required",
            Error::NotAHush => "not_a_hush",
            Error::UnsupportedVersion(_) => "unsupported_version",
            Error::Corrupt(_) => "corrupt",
            Error::Conflict => "conflict",
            Error::Locked => "locked",
            Error::NotFound(_) => "not_found",
            Error::Invalid(_) => "invalid",
            Error::Refused(_) => "refused",
            Error::Waiting(_) => "waiting",
            Error::Io(_) => "io",
            Error::Json(_) => "json",
        }
    }
}

pub type Result<T> = std::result::Result<T, Error>;
