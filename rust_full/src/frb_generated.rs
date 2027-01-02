use anyhow::Result;
use tokio::sync::mpsc::UnboundedSender;

#[derive(Clone)]
pub struct StreamSink<T> {
    tx: UnboundedSender<T>,
}

impl<T> StreamSink<T> {
    pub fn new(tx: UnboundedSender<T>) -> Self {
        Self { tx }
    }

    pub fn add(&self, value: T) -> Result<()> {
        self.tx
            .send(value)
            .map_err(|e| anyhow::anyhow!("StreamSink closed: {e}"))
    }
}
